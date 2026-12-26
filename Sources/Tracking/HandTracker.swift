import CoreVideo
import Foundation
import ImageIO
import os
import simd
import Vision
import VRHandsCore

public struct HandTrackingOutput: Sendable {
    public let hands2D: [HandSkeleton2D]
    public let latencyMs: Double
    public let averageConfidence: Float
    public let timestamp: TimeInterval
}

/// Runs Vision's DetectHumanHandPoseRequest off the render thread, dropping frames if busy.
public final class HandTracker: @unchecked Sendable {
    private let logger = Logger(subsystem: "com.ejemplo.vrhands", category: "HandTracker")
    private let lock = NSLock()
    private var isProcessing = false
    private var lastDispatchTimestamp: TimeInterval = 0
    private var targetHz: Double = 30.0
    private var latestOutput = HandTrackingOutput(
        hands2D: [],
        latencyMs: 0,
        averageConfidence: 0,
        timestamp: 0
    )

    public init() {}

    public func setTargetHz(_ hz: Double) {
        lock.lock()
        targetHz = max(5.0, min(60.0, hz))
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

                var hands: [HandSkeleton2D] = []
                hands.reserveCapacity(observations.count)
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
                    hands.append(HandSkeleton2D(
                        chirality: chirality,
                        joints: mapped,
                        timestamp: timestamp
                    ))
                }

                let latencyMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                let avgConf = confidenceCount > 0 ? confidenceSum / Float(confidenceCount) : 0

                let output = HandTrackingOutput(
                    hands2D: hands,
                    latencyMs: latencyMs,
                    averageConfidence: avgConf,
                    timestamp: timestamp
                )
                self.storeOutput(output)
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

    private func storeOutput(_ output: HandTrackingOutput) {
        lock.lock()
        latestOutput = output
        lock.unlock()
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
