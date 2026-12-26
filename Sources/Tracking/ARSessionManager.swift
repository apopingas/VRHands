import ARKit
import CoreMotion
import CoreVideo
import Foundation
import os
import simd
import VRHandsCore

public struct SendablePixelBuffer: @unchecked Sendable {
    public let buffer: CVPixelBuffer
    public init(_ buffer: CVPixelBuffer) {
        self.buffer = buffer
    }
}

public struct CapturedFrameData: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer
    public let cameraTransform: simd_float4x4
    public let intrinsics: simd_float3x3
    public let imageResolution: SIMD2<Int>
    public let timestamp: TimeInterval
}

private final class MotionStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var telemetry = MotionTelemetry.zero

    func updateMotion(userAccel: SIMD3<Float>, gravity: SIMD3<Float>, rotationRate: SIMD3<Float>) {
        lock.lock()
        telemetry.userAcceleration = userAccel
        telemetry.gravity = gravity
        telemetry.rotationRate = rotationRate
        lock.unlock()
    }

    func updateAltitude(_ meters: Float) {
        lock.lock()
        telemetry.relativeAltitudeMeters = meters
        telemetry.hasAltimeterData = true
        lock.unlock()
    }

    func snapshot() -> MotionTelemetry {
        lock.lock()
        let copy = telemetry
        lock.unlock()
        return copy
    }
}

private final class FrameBox: @unchecked Sendable {
    private let lock = NSLock()
    private var latestFrame: CapturedFrameData?
    private var latestPose = HeadPose.identity
    private var frozenPosition = SIMD3<Float>.zero
    private var hasFrozenPosition = false
    private var fallbackRotation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    private var lastMotionTimestamp: TimeInterval = 0

    func update(frame: CapturedFrameData, health: TrackingHealth, projection: simd_float4x4) {
        lock.lock()
        latestFrame = frame
        if health.isUsablePosition {
            latestPose = HeadPose(
                transform: frame.cameraTransform,
                projectionMatrix: projection,
                intrinsics: frame.intrinsics,
                imageResolution: frame.imageResolution,
                timestamp: frame.timestamp,
                trackingHealth: health
            )
            frozenPosition = latestPose.position
            hasFrozenPosition = true
            fallbackRotation = simd_quatf(frame.cameraTransform)
        } else {
            // Freeze position when ARKit loses tracking, keep rotating via CoreMotion.
            var transform = simd_float4x4(fallbackRotation)
            let pos = hasFrozenPosition ? frozenPosition : latestPose.position
            transform.columns.3 = SIMD4<Float>(pos.x, pos.y, pos.z, 1.0)
            latestPose = HeadPose(
                transform: transform,
                projectionMatrix: projection,
                intrinsics: frame.intrinsics,
                imageResolution: frame.imageResolution,
                timestamp: frame.timestamp,
                trackingHealth: health
            )
        }
        lock.unlock()
    }

    func updateHealth(_ health: TrackingHealth) {
        lock.lock()
        latestPose.trackingHealth = health
        lock.unlock()
    }

    func integrateGyro(rotationRate: SIMD3<Float>, timestamp: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        if lastMotionTimestamp == 0 {
            lastMotionTimestamp = timestamp
            return
        }
        let dt = Float(min(max(timestamp - lastMotionTimestamp, 0), 0.05))
        lastMotionTimestamp = timestamp
        let omega = rotationRate
        let angle = simd_length(omega) * dt
        if angle > 1e-5 {
            let axis = omega / simd_length(omega)
            let dq = simd_quatf(angle: angle, axis: axis)
            fallbackRotation = simd_normalize(fallbackRotation * dq)
        }
    }

    func latestPixelBuffer() -> CapturedFrameData? {
        lock.lock()
        let frame = latestFrame
        lock.unlock()
        return frame
    }

    func currentPose() -> HeadPose {
        lock.lock()
        let pose = latestPose
        lock.unlock()
        return pose
    }
}

public final class ARSessionManager: NSObject, ARSessionDelegate, @unchecked Sendable {
    private let logger = Logger(subsystem: "com.ejemplo.vrhands", category: "ARSession")
    public let session = ARSession()

    private let motionManager = CMMotionManager()
    private let altimeter = CMAltimeter()
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.ejemplo.vrhands.motion"
        q.qualityOfService = .userInteractive
        q.maxConcurrentOperationCount = 1
        return q
    }()

    private let motionBox = MotionStateBox()
    private let frameBox = FrameBox()

    public var onFrameCaptured: ((CapturedFrameData) -> Void)?

    public override init() {
        super.init()
        session.delegate = self
    }

    public func start() {
        guard ARWorldTrackingConfiguration.isSupported else {
            frameBox.updateHealth(.unavailable)
            logger.error("ARWorldTrackingConfiguration is not supported on this device")
            return
        }

        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        config.worldAlignment = .gravity
        config.isAutoFocusEnabled = true

        if let chosen = Self.selectModerate60FPSFormat(from: ARWorldTrackingConfiguration.supportedVideoFormats) {
            config.videoFormat = chosen
            logger.info("Selected AR videoFormat: \(Int(chosen.imageResolution.width))x\(Int(chosen.imageResolution.height)) @ \(chosen.framesPerSecond) fps")
        }

        session.run(config, options: [.resetTracking, .removeExistingAnchors])
        startMotionSensors()
    }

    public func pause() {
        session.pause()
        motionManager.stopDeviceMotionUpdates()
        altimeter.stopRelativeAltitudeUpdates()
    }

    private func startMotionSensors() {
        if motionManager.isDeviceMotionAvailable {
            motionManager.deviceMotionUpdateInterval = 1.0 / 100.0
            motionManager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: motionQueue) { [weak self] motion, _ in
                guard let self, let motion else { return }
                let ua = SIMD3<Float>(
                    Float(motion.userAcceleration.x),
                    Float(motion.userAcceleration.y),
                    Float(motion.userAcceleration.z)
                )
                let g = SIMD3<Float>(
                    Float(motion.gravity.x),
                    Float(motion.gravity.y),
                    Float(motion.gravity.z)
                )
                let rr = SIMD3<Float>(
                    Float(motion.rotationRate.x),
                    Float(motion.rotationRate.y),
                    Float(motion.rotationRate.z)
                )
                self.motionBox.updateMotion(userAccel: ua, gravity: g, rotationRate: rr)
                self.frameBox.integrateGyro(rotationRate: rr, timestamp: motion.timestamp)
            }
        }

        if CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.startRelativeAltitudeUpdates(to: motionQueue) { [weak self] data, _ in
                guard let self, let data else { return }
                self.motionBox.updateAltitude(data.relativeAltitude.floatValue)
            }
        }
    }

    private static func selectModerate60FPSFormat(
        from formats: [ARConfiguration.VideoFormat]
    ) -> ARConfiguration.VideoFormat? {
        let fps60 = formats.filter { $0.framesPerSecond == 60 }
        let pool = fps60.isEmpty ? formats : fps60
        // Prefer resolution closest to 1280x720 for iPhone 12 mini A14 thermal headroom.
        return pool.min { a, b in
            let areaA = abs(Double(a.imageResolution.width * a.imageResolution.height) - (1280.0 * 720.0))
            let areaB = abs(Double(b.imageResolution.width * b.imageResolution.height) - (1280.0 * 720.0))
            return areaA < areaB
        }
    }

    public func currentHeadPose() -> HeadPose {
        frameBox.currentPose()
    }

    public func currentFrame() -> CapturedFrameData? {
        frameBox.latestPixelBuffer()
    }

    public func currentMotionTelemetry() -> MotionTelemetry {
        motionBox.snapshot()
    }

    // MARK: - ARSessionDelegate

    public func session(_ session: ARSession, didUpdate frame: ARFrame) {
        // Extract only needed values; never retain ARFrame itself.
        let camera = frame.camera
        let res = camera.imageResolution
        let captured = CapturedFrameData(
            pixelBuffer: frame.capturedImage,
            cameraTransform: camera.transform,
            intrinsics: camera.intrinsics,
            imageResolution: SIMD2<Int>(Int(res.width), Int(res.height)),
            timestamp: frame.timestamp
        )

        let health = Self.mapTrackingState(camera.trackingState)
        let proj = camera.projectionMatrix(
            for: .landscapeRight,
            viewportSize: CGSize(width: res.width, height: res.height),
            zNear: 0.05,
            zFar: 100.0
        )

        frameBox.update(frame: captured, health: health, projection: proj)
        onFrameCaptured?(captured)
    }

    public func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        frameBox.updateHealth(Self.mapTrackingState(camera.trackingState))
    }

    public func sessionWasInterrupted(_ session: ARSession) {
        frameBox.updateHealth(.interrupted)
        logger.warning("ARSession interrupted")
    }

    public func sessionInterruptionEnded(_ session: ARSession) {
        frameBox.updateHealth(.initializing)
        logger.info("ARSession interruption ended")
    }

    public func session(_ session: ARSession, didFailWithError error: Error) {
        frameBox.updateHealth(.unavailable)
        logger.error("ARSession failed: \(error.localizedDescription)")
    }

    private static func mapTrackingState(_ state: ARCamera.TrackingState) -> TrackingHealth {
        switch state {
        case .normal:
            return .normal
        case .notAvailable:
            return .unavailable
        case .limited(let reason):
            switch reason {
            case .initializing:
                return .initializing
            case .excessiveMotion:
                return .limitedExcessiveMotion
            case .insufficientFeatures:
                return .limitedInsufficientFeatures
            case .relocalizing:
                return .limitedRelocalizing
            @unknown default:
                return .initializing
            }
        }
    }
}
