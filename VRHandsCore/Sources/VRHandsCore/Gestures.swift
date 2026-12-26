import Foundation
import simd

public struct PinchState: Sendable, Equatable {
    public var isPinching: Bool
    public var normalizedRatio: Float
    public var consecutiveBelow: Int
    public var consecutiveAbove: Int
    public var pinchStartTime: TimeInterval?

    public static let idle = PinchState(
        isPinching: false,
        normalizedRatio: 1.0,
        consecutiveBelow: 0,
        consecutiveAbove: 0,
        pinchStartTime: nil
    )
}

public enum GestureEvent: Sendable, Equatable {
    case pinchBegan(chirality: HandChirality)
    case pinchEnded(chirality: HandChirality, isShortClick: Bool)
    case dragMoved(chirality: HandChirality, delta: SIMD2<Float>)
    case twoHandResize(scaleDelta: Float)
    case palmMenuTriggered
}

/// Hysteresis + debounce pinch detector and multi-hand gesture state machine.
public struct GestureRecognizer: Sendable {
    public var activateThreshold: Float
    public var releaseThreshold: Float
    public var requiredConsecutiveFrames: Int
    public var shortClickMaxDuration: TimeInterval
    public var palmHoldDuration: TimeInterval

    public private(set) var leftPinch = PinchState.idle
    public private(set) var rightPinch = PinchState.idle
    private var previousPinchPos: [HandChirality: SIMD2<Float>] = [:]
    private var previousTwoHandDistance: Float?
    private var palmHoldStart: TimeInterval?
    private var palmMenuFired = false

    public init(
        activateThreshold: Float = 0.25,
        releaseThreshold: Float = 0.35,
        requiredConsecutiveFrames: Int = 3,
        shortClickMaxDuration: TimeInterval = 0.30,
        palmHoldDuration: TimeInterval = 1.0
    ) {
        self.activateThreshold = activateThreshold
        self.releaseThreshold = releaseThreshold
        self.requiredConsecutiveFrames = max(1, requiredConsecutiveFrames)
        self.shortClickMaxDuration = shortClickMaxDuration
        self.palmHoldDuration = palmHoldDuration
    }

    public mutating func reset() {
        leftPinch = .idle
        rightPinch = .idle
        previousPinchPos.removeAll()
        previousTwoHandDistance = nil
        palmHoldStart = nil
        palmMenuFired = false
    }

    public mutating func update(
        hands: [HandSkeleton2D],
        timestamp: TimeInterval
    ) -> [GestureEvent] {
        var events: [GestureEvent] = []
        var activePinchPositions: [HandChirality: SIMD2<Float>] = [:]
        var sawPalmFacing = false

        var seenLeft = false
        var seenRight = false

        for hand in hands {
            let key: HandChirality = hand.chirality == .left ? .left : .right
            if key == .left { seenLeft = true } else { seenRight = true }

            if HandDepthEstimator.isPalmFacingCamera(skeleton: hand) {
                sawPalmFacing = true
            }

            if let thumb = hand.validJoint(.thumbTip),
               let index = hand.validJoint(.indexTip),
               let palm = HandDepthEstimator.palmSizeNormalized(skeleton: hand),
               palm > 1e-4 {
                let ratio = simd_distance(thumb.position, index.position) / palm
                let pinchPos = (thumb.position + index.position) * 0.5
                var state = key == .left ? leftPinch : rightPinch
                state.normalizedRatio = ratio

                if !state.isPinching {
                    if ratio < activateThreshold {
                        state.consecutiveBelow += 1
                        state.consecutiveAbove = 0
                        if state.consecutiveBelow >= requiredConsecutiveFrames {
                            state.isPinching = true
                            state.pinchStartTime = timestamp
                            previousPinchPos[key] = pinchPos
                            events.append(.pinchBegan(chirality: key))
                        }
                    } else {
                        state.consecutiveBelow = 0
                    }
                } else {
                    if ratio > releaseThreshold {
                        state.consecutiveAbove += 1
                        state.consecutiveBelow = 0
                        if state.consecutiveAbove >= requiredConsecutiveFrames {
                            let duration = timestamp - (state.pinchStartTime ?? timestamp)
                            state.isPinching = false
                            state.pinchStartTime = nil
                            previousPinchPos.removeValue(forKey: key)
                            events.append(.pinchEnded(
                                chirality: key,
                                isShortClick: duration <= shortClickMaxDuration
                            ))
                        }
                    } else {
                        state.consecutiveAbove = 0
                        if let prev = previousPinchPos[key] {
                            let delta = pinchPos - prev
                            if simd_length(delta) > 0.001 {
                                events.append(.dragMoved(chirality: key, delta: delta))
                            }
                        }
                        previousPinchPos[key] = pinchPos
                    }
                }

                if state.isPinching {
                    activePinchPositions[key] = pinchPos
                }

                if key == .left { leftPinch = state } else { rightPinch = state }
            }
        }

        // Release pinch cleanly if hand disappears.
        if !seenLeft && leftPinch.isPinching {
            leftPinch = .idle
            previousPinchPos.removeValue(forKey: .left)
            events.append(.pinchEnded(chirality: .left, isShortClick: false))
        }
        if !seenRight && rightPinch.isPinching {
            rightPinch = .idle
            previousPinchPos.removeValue(forKey: .right)
            events.append(.pinchEnded(chirality: .right, isShortClick: false))
        }

        // Two-hand resize when both hands are pinching.
        if let lp = activePinchPositions[.left], let rp = activePinchPositions[.right] {
            let dist = simd_distance(lp, rp)
            if let prevDist = previousTwoHandDistance, prevDist > 1e-4 {
                let scaleDelta = dist / prevDist
                if abs(scaleDelta - 1.0) > 0.005 {
                    events.append(.twoHandResize(scaleDelta: scaleDelta))
                }
            }
            previousTwoHandDistance = dist
        } else {
            previousTwoHandDistance = nil
        }

        // Palm facing camera hold -> menu trigger.
        if sawPalmFacing && !leftPinch.isPinching && !rightPinch.isPinching {
            if let start = palmHoldStart {
                if !palmMenuFired && (timestamp - start) >= palmHoldDuration {
                    palmMenuFired = true
                    events.append(.palmMenuTriggered)
                }
            } else {
                palmHoldStart = timestamp
                palmMenuFired = false
            }
        } else {
            palmHoldStart = nil
            palmMenuFired = false
        }

        return events
    }

    public func palmMenuProgress(at timestamp: TimeInterval) -> Float {
        guard let start = palmHoldStart, palmHoldDuration > 0 else { return 0 }
        return min(max(Float((timestamp - start) / palmHoldDuration), 0), 1)
    }
}
