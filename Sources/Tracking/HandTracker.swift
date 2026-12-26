import CoreVideo
import Foundation
import ImageIO
import os
import simd
import Vision
import VRHandsCore

public struct HandTrackingOutput: Sendable {
    public let hands2D: [HandSkeleton2D]
    public let hands3D: [HandSkeleton3D]
    public let events: [GestureEvent]
    public let leftPinch: PinchState
    public let rightPinch: PinchState
    public let palmMenuProgress: Float
    public let latencyMs: Double
    public let averageConfidence: Float
    public let timestamp: TimeInterval

    public static let empty = HandTrackingOutput(
        hands2D: [],
        hands3D: [],
        events: [],
        leftPinch: .idle,
        rightPinch: .idle,
        palmMenuProgress: 0,
        latencyMs: 0,
        averageConfidence: 0,
        timestamp: 0
    )
}

/// Runs Vision's DetectHumanHandPoseRequest off the render thread, applies One Euro filtering,
/// monocular depth estimation, and pinch/palm gesture recognition.
public final class HandTracker: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.ejemplo.vrhands", category: "HandTracker")
    private let lock = NSLock()
    private var isProcessing = false
    private var lastDispatchTimestamp: TimeInterval = 0
    private var targetHz: Double = 30.0
    private var latestOutput = HandTrackingOutput.empty

    private var leftFilter = HandSkeleton2DFilter(minCutoff: 1.5, beta: 0.04, dCutoff: 1.0)
    private var rightFilter = HandSkeleton2DFilter(minCutoff: 1.5, beta: 0.04, dCutoff: 1.0)
    private var depthEstimator = HandDepthEstimator()
    private var gestureRecognizer = GestureRecognizer()
    private var pendingCalibration = false

    public var onGestureEvents: (@Sendable ([GestureEvent]) -> Void)?

    public init() {}

    public func setTargetHz(_ hz: Double) {
        lock.lock()
        targetHz = max(5.0, min(60.0, hz))
        lock.unlock()
    }

    public func requestDepthCalibration40cm() {
        lock.lock()
        pendingCalibration = true
        lock.unlock()
    }

    public func currentOutput() -> HandTrackingOutput {
        lock.lock()
        let out = latestOutput
        lock.unlock()
        return out
    }

    public func process(frame: CapturedFrameData, orientation: CGImagePropertyOrientation = .up) {
        let now = frame.timestamp
        lock.lock()
        let minInterval = 1.0 / targetHz
        if isProcessing || (now - lastDispatchTimestamp) < minInterval {
            lock.unlock()
            return
        }
        isProcessing = true
        lastDispatchTimestamp = now
        lock.unlock()

        let pixelBufferBox = SendablePixelBuffer(frame.pixelBuffer)
        let cameraTransform = frame.cameraTransform
        let intrinsics = frame.intrinsics
        let imageSize = frame.imageResolution
        let timestamp = frame.timestamp

        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            let start = CFAbsoluteTimeGetCurrent()
            defer {
                self.finishProcessing()
            }

            do {
                var request = DetectHumanHandPoseRequest()
                request.maximumHandCount = 2
                let observations = try await request.perform(
                    on: pixelBufferBox.buffer,
                    orientation: orientation
                )

                var rawHands: [HandSkeleton2D] = []
                rawHands.reserveCapacity(observations.count)
                var confidenceSum: Float = 0
                var confidenceCount = 0

                for observation in observations {
                    let rawJoints = observation.allJoints(in: nil)
                    var mapped: [HandJointName: HandJoint2D] = [:]
                    mapped.reserveCapacity(21)

                    for (visionName, joint) in rawJoints {
                        guard joint.confidence >= 0.4,
                              let ourName = Self.mapJointName(visionName) else {
                            continue
                        }
                        let pt = joint.location.cgPoint
                        mapped[ourName] = HandJoint2D.fromVision(
                            x: Float(pt.x),
                            y: Float(pt.y),
                            confidence: joint.confidence
                        )
                        confidenceSum += joint.confidence
                        confidenceCount += 1
                    }

                    guard !mapped.isEmpty else { continue }
                    let chirality: HandChirality
                    switch observation.chirality {
                    case .left: chirality = .left
                    case .right: chirality = .right
                    default: chirality = .unknown
                    }
                    rawHands.append(HandSkeleton2D(
                        chirality: chirality,
                        joints: mapped,
                        timestamp: timestamp
                    ))
                }

                let latencyMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                let avgConf = confidenceCount > 0 ? confidenceSum / Float(confidenceCount) : 0

                let output = self.updateTrackingPipeline(
                    rawHands: rawHands,
                    intrinsics: intrinsics,
                    cameraTransform: cameraTransform,
                    imageSize: imageSize,
                    latencyMs: latencyMs,
                    averageConfidence: avgConf,
                    timestamp: timestamp
                )
                if !output.events.isEmpty {
                    self.onGestureEvents?(output.events)
                }
            } catch {
                self.logger.debug("Hand pose detection error: \(error.localizedDescription)")
            }
        }
    }

    private func finishProcessing() {
        lock.lock()
        isProcessing = false
        lock.unlock()
    }

    private func updateTrackingPipeline(
        rawHands: [HandSkeleton2D],
        intrinsics: simd_float3x3,
        cameraTransform: simd_float4x4,
        imageSize: SIMD2<Int>,
        latencyMs: Double,
        averageConfidence: Float,
        timestamp: TimeInterval
    ) -> HandTrackingOutput {
        lock.lock()
        defer { lock.unlock() }

        var smoothed2D: [HandSkeleton2D] = []
        smoothed2D.reserveCapacity(rawHands.count)
        var hands3D: [HandSkeleton3D] = []
        hands3D.reserveCapacity(rawHands.count)

        var sawLeft = false
        var sawRight = false

        for hand in rawHands {
            let filtered: HandSkeleton2D
            if hand.chirality == .left {
                sawLeft = true
                filtered = leftFilter.filter(hand)
            } else {
                sawRight = true
                filtered = rightFilter.filter(hand)
            }
            smoothed2D.append(filtered)

            if pendingCalibration {
                let sizeF = SIMD2<Float>(Float(max(imageSize.x, 1)), Float(max(imageSize.y, 1)))
                let ok = depthEstimator.calibrate(
                    skeleton: filtered,
                    fx: intrinsics.columns.0.x,
                    imageSize: sizeF,
                    knownDistanceMeters: 0.40
                )
                if ok {
                    pendingCalibration = false
                }
            }

            if let h3d = depthEstimator.unprojectToWorld(
                skeleton: filtered,
                intrinsics: intrinsics,
                cameraTransform: cameraTransform,
                imageSize: imageSize
            ) {
                hands3D.append(h3d)
            }
        }

        if !sawLeft { leftFilter.reset() }
        if !sawRight { rightFilter.reset() }

        let events = gestureRecognizer.update(hands: smoothed2D, timestamp: timestamp)
        let output = HandTrackingOutput(
            hands2D: smoothed2D,
            hands3D: hands3D,
            events: events,
            leftPinch: gestureRecognizer.leftPinch,
            rightPinch: gestureRecognizer.rightPinch,
            palmMenuProgress: gestureRecognizer.palmMenuProgress(at: timestamp),
            latencyMs: latencyMs,
            averageConfidence: averageConfidence,
            timestamp: timestamp
        )
        latestOutput = output
        return output
    }

    private static func mapJointName(_ name: HumanHandPoseObservation.JointName) -> HandJointName? {
        switch name {
        case .wrist: return .wrist
        case .thumbCMC: return .thumbCMC
        case .thumbMP: return .thumbMP
        case .thumbIP: return .thumbIP
        case .thumbTip: return .thumbTip
        case .indexMCP: return .indexMCP
        case .indexPIP: return .indexPIP
        case .indexDIP: return .indexDIP
        case .indexTip: return .indexTip
        case .middleMCP: return .middleMCP
        case .middlePIP: return .middlePIP
        case .middleDIP: return .middleDIP
        case .middleTip: return .middleTip
        case .ringMCP: return .ringMCP
        case .ringPIP: return .ringPIP
        case .ringDIP: return .ringDIP
        case .ringTip: return .ringTip
        case .littleMCP: return .littleMCP
        case .littlePIP: return .littlePIP
        case .littleDIP: return .littleDIP
        case .littleTip: return .littleTip
        @unknown default: return nil
        }
    }
}
