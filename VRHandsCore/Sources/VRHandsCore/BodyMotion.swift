import Foundation
import simd

public struct BodyMotionConfig: Sendable, Equatable {
    public var calibrationDuration: TimeInterval
    public var crouchDropMeters: Float
    public var crouchHoldDuration: TimeInterval
    public var standToleranceMeters: Float
    public var jumpFreeFallThresholdG: Float
    public var jumpFreeFallMinDuration: TimeInterval
    public var jumpHeightRiseMeters: Float
    public var jumpImpulseThresholdG: Float

    public static let `default` = BodyMotionConfig(
        calibrationDuration: 3.0,
        crouchDropMeters: 0.30,
        crouchHoldDuration: 0.20,
        standToleranceMeters: 0.10,
        jumpFreeFallThresholdG: 0.35,
        jumpFreeFallMinDuration: 0.15,
        jumpHeightRiseMeters: 0.08,
        jumpImpulseThresholdG: 0.35
    )

    public init(
        calibrationDuration: TimeInterval = 3.0,
        crouchDropMeters: Float = 0.30,
        crouchHoldDuration: TimeInterval = 0.20,
        standToleranceMeters: Float = 0.10,
        jumpFreeFallThresholdG: Float = 0.35,
        jumpFreeFallMinDuration: TimeInterval = 0.15,
        jumpHeightRiseMeters: Float = 0.08,
        jumpImpulseThresholdG: Float = 0.35
    ) {
        self.calibrationDuration = calibrationDuration
        self.crouchDropMeters = crouchDropMeters
        self.crouchHoldDuration = crouchHoldDuration
        self.standToleranceMeters = standToleranceMeters
        self.jumpFreeFallThresholdG = jumpFreeFallThresholdG
        self.jumpFreeFallMinDuration = jumpFreeFallMinDuration
        self.jumpHeightRiseMeters = jumpHeightRiseMeters
        self.jumpImpulseThresholdG = jumpImpulseThresholdG
    }
}

/// Detects standing calibration (3 s), crouching (>30 cm for 0.2 s), standing (<10 cm),
/// and jumping (upward impulse + free fall ~0 g > 0.15 s + ARKit height rise).
public struct BodyMotionDetector: Sendable {
    public var config: BodyMotionConfig
    public private(set) var state: BodyMotionState = .standing
    public private(set) var referenceHeightMeters: Float?
    public private(set) var isCalibrating = false

    private var calibrationStartTime: TimeInterval?
    private var calibrationSamples: [Float] = []

    private var crouchCandidateStart: TimeInterval?
    private var lastImpulseTime: TimeInterval?
    private var freeFallStart: TimeInterval?
    private var preJumpHeight: Float = 0
    private var lastHeadPosition = SIMD3<Float>.zero

    public init(config: BodyMotionConfig = .default) {
        self.config = config
    }

    public mutating func startCalibration() {
        isCalibrating = true
        calibrationStartTime = nil
        calibrationSamples.removeAll()
    }

    /// Immediate seated/custom recalibration using the current head height.
    public mutating func recalibrateNow(currentHeightMeters: Float) {
        referenceHeightMeters = currentHeightMeters
        isCalibrating = false
        calibrationStartTime = nil
        calibrationSamples.removeAll()
        state = .standing
        crouchCandidateStart = nil
        freeFallStart = nil
    }

    public func calibrationProgress(at timestamp: TimeInterval) -> Float {
        guard isCalibrating, let start = calibrationStartTime, config.calibrationDuration > 0 else {
            return isCalibrating ? 0 : 1
        }
        return min(max(Float((timestamp - start) / config.calibrationDuration), 0), 1)
    }

    public mutating func update(
        headPosition: SIMD3<Float>,
        telemetry: MotionTelemetry,
        timestamp: TimeInterval
    ) -> [BodyMotionEvent] {
        var events: [BodyMotionEvent] = []

        if simd_distance(headPosition, lastHeadPosition) > 0.005 {
            lastHeadPosition = headPosition
            events.append(.headMoved(position: headPosition))
        }

        let height = headPosition.y

        if isCalibrating {
            if calibrationStartTime == nil {
                calibrationStartTime = timestamp
            }
            calibrationSamples.append(height)
            if let start = calibrationStartTime,
               (timestamp - start) >= config.calibrationDuration,
               !calibrationSamples.isEmpty {
                let avg = calibrationSamples.reduce(Float(0), +) / Float(calibrationSamples.count)
                referenceHeightMeters = avg
                isCalibrating = false
                calibrationStartTime = nil
                calibrationSamples.removeAll()
                state = .standing
                events.append(.standing)
            }
            return events
        }

        guard let refHeight = referenceHeightMeters else {
            return events
        }

        // Jump detection: upward impulse (while grounded/pushing off) -> free fall -> ARKit height rise.
        let totalG = telemetry.totalAccelerationG
        let upwardAccel = simd_dot(telemetry.userAcceleration, -simd_normalize(telemetry.gravity))
        if totalG >= config.jumpFreeFallThresholdG && upwardAccel > config.jumpImpulseThresholdG {
            lastImpulseTime = timestamp
            preJumpHeight = height
        }

        if totalG < config.jumpFreeFallThresholdG {
            if freeFallStart == nil {
                freeFallStart = timestamp
            }
            let freeFallDuration = timestamp - (freeFallStart ?? timestamp)
            let hadRecentImpulse = (lastImpulseTime != nil) && ((timestamp - (lastImpulseTime ?? 0)) < 0.8)
            let roseInARKit = (height - preJumpHeight) >= config.jumpHeightRiseMeters

            if freeFallDuration >= config.jumpFreeFallMinDuration && hadRecentImpulse && roseInARKit {
                if state != .jumping {
                    state = .jumping
                    events.append(.jumping)
                }
            }
        } else {
            freeFallStart = nil
            if state == .jumping && abs(height - refHeight) <= config.standToleranceMeters {
                state = .standing
                events.append(.standing)
            }
        }

        // Crouch / stand detection (skipped while airborne).
        if state != .jumping {
            let drop = refHeight - height
            if drop > config.crouchDropMeters {
                if crouchCandidateStart == nil {
                    crouchCandidateStart = timestamp
                }
                let held = timestamp - (crouchCandidateStart ?? timestamp)
                if held >= config.crouchHoldDuration && state != .crouching {
                    state = .crouching
                    events.append(.crouching)
                }
            } else {
                crouchCandidateStart = nil
                if state == .crouching && abs(drop) <= config.standToleranceMeters {
                    state = .standing
                    events.append(.standing)
                }
            }
        }

        return events
    }
}
