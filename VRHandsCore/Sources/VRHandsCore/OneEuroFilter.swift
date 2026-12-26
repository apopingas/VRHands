import Foundation
import simd

/// Scalar One Euro Filter (Casiez et al., 2012) to suppress jitter with low latency.
public struct OneEuroFilterScalar: Sendable {
    public var minCutoff: Float
    public var beta: Float
    public var dCutoff: Float

    private var prevValue: Float?
    private var prevDerivative: Float = 0
    private var prevTimestamp: TimeInterval?

    public init(minCutoff: Float = 1.5, beta: Float = 0.04, dCutoff: Float = 1.0) {
        self.minCutoff = max(0.01, minCutoff)
        self.beta = max(0.0, beta)
        self.dCutoff = max(0.01, dCutoff)
    }

    public mutating func reset() {
        prevValue = nil
        prevDerivative = 0
        prevTimestamp = nil
    }

    public mutating func filter(_ value: Float, timestamp: TimeInterval) -> Float {
        guard value.isFinite, timestamp.isFinite else {
            return prevValue ?? 0
        }
        guard let prevVal = prevValue, let prevTime = prevTimestamp else {
            prevValue = value
            prevTimestamp = timestamp
            prevDerivative = 0
            return value
        }

        let dt = Float(timestamp - prevTime)
        if dt <= 1e-6 {
            return prevVal
        }

        let dx = (value - prevVal) / dt
        let aD = Self.alpha(cutoff: dCutoff, dt: dt)
        let edx = Self.exponentialSmooth(alpha: aD, current: dx, previous: prevDerivative)

        let cutoff = minCutoff + beta * abs(edx)
        let a = Self.alpha(cutoff: cutoff, dt: dt)
        let filtered = Self.exponentialSmooth(alpha: a, current: value, previous: prevVal)

        prevValue = filtered
        prevDerivative = edx
        prevTimestamp = timestamp
        return filtered
    }

    private static func alpha(cutoff: Float, dt: Float) -> Float {
        let tau = 1.0 / (2.0 * Float.pi * cutoff)
        return 1.0 / (1.0 + tau / dt)
    }

    private static func exponentialSmooth(alpha: Float, current: Float, previous: Float) -> Float {
        alpha * current + (1.0 - alpha) * previous
    }
}

/// 2D One Euro Filter for normalized image coordinates.
public struct OneEuroFilter2D: Sendable {
    private var fx: OneEuroFilterScalar
    private var fy: OneEuroFilterScalar

    public init(minCutoff: Float = 1.5, beta: Float = 0.04, dCutoff: Float = 1.0) {
        self.fx = OneEuroFilterScalar(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
        self.fy = OneEuroFilterScalar(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
    }

    public mutating func reset() {
        fx.reset()
        fy.reset()
    }

    public mutating func filter(_ value: SIMD2<Float>, timestamp: TimeInterval) -> SIMD2<Float> {
        SIMD2<Float>(
            fx.filter(value.x, timestamp: timestamp),
            fy.filter(value.y, timestamp: timestamp)
        )
    }
}

/// 3D One Euro Filter for world-space joint positions.
public struct OneEuroFilter3D: Sendable {
    private var fx: OneEuroFilterScalar
    private var fy: OneEuroFilterScalar
    private var fz: OneEuroFilterScalar

    public init(minCutoff: Float = 1.8, beta: Float = 0.06, dCutoff: Float = 1.0) {
        self.fx = OneEuroFilterScalar(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
        self.fy = OneEuroFilterScalar(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
        self.fz = OneEuroFilterScalar(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
    }

    public mutating func reset() {
        fx.reset()
        fy.reset()
        fz.reset()
    }

    public mutating func filter(_ value: SIMD3<Float>, timestamp: TimeInterval) -> SIMD3<Float> {
        SIMD3<Float>(
            fx.filter(value.x, timestamp: timestamp),
            fy.filter(value.y, timestamp: timestamp),
            fz.filter(value.z, timestamp: timestamp)
        )
    }
}

/// Filters all 21 joints of a hand independently in 2D.
public struct HandSkeleton2DFilter: Sendable {
    private var filters: [HandJointName: OneEuroFilter2D] = [:]
    private let minCutoff: Float
    private let beta: Float
    private let dCutoff: Float

    public init(minCutoff: Float = 1.5, beta: Float = 0.04, dCutoff: Float = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.dCutoff = dCutoff
    }

    public mutating func reset() {
        filters.removeAll()
    }

    public mutating func filter(_ skeleton: HandSkeleton2D) -> HandSkeleton2D {
        var result: [HandJointName: HandJoint2D] = [:]
        result.reserveCapacity(skeleton.joints.count)
        for (name, joint) in skeleton.joints {
            var f = filters[name] ?? OneEuroFilter2D(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
            let smoothed = f.filter(joint.position, timestamp: skeleton.timestamp)
            filters[name] = f
            result[name] = HandJoint2D(position: smoothed, confidence: joint.confidence)
        }
        return HandSkeleton2D(
            chirality: skeleton.chirality,
            joints: result,
            timestamp: skeleton.timestamp
        )
    }
}
