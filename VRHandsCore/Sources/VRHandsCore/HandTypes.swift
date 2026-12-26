import Foundation
import simd

public enum HandChirality: String, Sendable, CaseIterable, Codable {
    case left
    case right
    case unknown
}

/// The 21 anatomical hand joints matching Apple Vision's HumanHandPoseObservation.JointName.
public enum HandJointName: Int, CaseIterable, Sendable, Codable {
    case wrist = 0
    case thumbCMC = 1
    case thumbMP = 2
    case thumbIP = 3
    case thumbTip = 4
    case indexMCP = 5
    case indexPIP = 6
    case indexDIP = 7
    case indexTip = 8
    case middleMCP = 9
    case middlePIP = 10
    case middleDIP = 11
    case middleTip = 12
    case ringMCP = 13
    case ringPIP = 14
    case ringDIP = 15
    case ringTip = 16
    case littleMCP = 17
    case littlePIP = 18
    case littleDIP = 19
    case littleTip = 20
}

/// Standard 20 bone connections forming a 21-joint hand skeleton.
public let handBoneConnections: [(HandJointName, HandJointName)] = [
    // Thumb
    (.wrist, .thumbCMC), (.thumbCMC, .thumbMP), (.thumbMP, .thumbIP), (.thumbIP, .thumbTip),
    // Index
    (.wrist, .indexMCP), (.indexMCP, .indexPIP), (.indexPIP, .indexDIP), (.indexDIP, .indexTip),
    // Middle
    (.wrist, .middleMCP), (.middleMCP, .middlePIP), (.middlePIP, .middleDIP), (.middleDIP, .middleTip),
    // Ring
    (.wrist, .ringMCP), (.ringMCP, .ringPIP), (.ringPIP, .ringDIP), (.ringDIP, .ringTip),
    // Little
    (.wrist, .littleMCP), (.littleMCP, .littlePIP), (.littlePIP, .littleDIP), (.littleDIP, .littleTip)
]

public struct HandJoint2D: Sendable, Equatable {
    /// Normalized image coordinates with origin at top-left (x: 0...1, y: 0...1).
    public var position: SIMD2<Float>
    public var confidence: Float

    public init(position: SIMD2<Float>, confidence: Float) {
        self.position = position
        self.confidence = confidence
    }

    /// Converts Vision's bottom-left normalized coordinate to top-left image coordinate.
    public static func fromVision(x: Float, y: Float, confidence: Float) -> HandJoint2D {
        HandJoint2D(position: SIMD2<Float>(x, 1.0 - y), confidence: confidence)
    }

    public func isValid(minConfidence: Float = 0.4) -> Bool {
        confidence >= minConfidence && position.x.isFinite && position.y.isFinite
    }
}

public struct HandSkeleton2D: Sendable, Equatable {
    public var chirality: HandChirality
    public var joints: [HandJointName: HandJoint2D]
    public var timestamp: TimeInterval
    public var averageConfidence: Float {
        guard !joints.isEmpty else { return 0 }
        let sum = joints.values.reduce(Float(0)) { $0 + $1.confidence }
        return sum / Float(joints.count)
    }

    public init(
        chirality: HandChirality,
        joints: [HandJointName: HandJoint2D],
        timestamp: TimeInterval
    ) {
        self.chirality = chirality
        self.joints = joints
        self.timestamp = timestamp
    }

    public func validJoint(
        _ name: HandJointName,
        minConfidence: Float = 0.4
    ) -> HandJoint2D? {
        guard let joint = joints[name], joint.isValid(minConfidence: minConfidence) else {
            return nil
        }
        return joint
    }
}

public struct HandSkeleton3D: Sendable, Equatable {
    public var chirality: HandChirality
    public var joints: [HandJointName: SIMD3<Float>]
    public var confidence: Float
    public var timestamp: TimeInterval
    public var estimatedDepthMeters: Float
    public var isPalmFacingCamera: Bool

    public init(
        chirality: HandChirality,
        joints: [HandJointName: SIMD3<Float>],
        confidence: Float,
        timestamp: TimeInterval,
        estimatedDepthMeters: Float,
        isPalmFacingCamera: Bool = false
    ) {
        self.chirality = chirality
        self.joints = joints
        self.confidence = confidence
        self.timestamp = timestamp
        self.estimatedDepthMeters = estimatedDepthMeters
        self.isPalmFacingCamera = isPalmFacingCamera
    }
}

public enum BodyMotionState: String, Sendable, Equatable {
    case standing
    case crouching
    case jumping
}

public enum BodyMotionEvent: Sendable, Equatable {
    case standing
    case crouching
    case jumping
    case headMoved(position: SIMD3<Float>)
}

public struct MotionTelemetry: Sendable, Equatable {
    public var userAcceleration: SIMD3<Float>
    public var gravity: SIMD3<Float>
    public var rotationRate: SIMD3<Float>
    public var relativeAltitudeMeters: Float
    public var hasAltimeterData: Bool

    public static let zero = MotionTelemetry(
        userAcceleration: .zero,
        gravity: SIMD3<Float>(0, -1, 0),
        rotationRate: .zero,
        relativeAltitudeMeters: 0,
        hasAltimeterData: false
    )

    public init(
        userAcceleration: SIMD3<Float>,
        gravity: SIMD3<Float>,
        rotationRate: SIMD3<Float>,
        relativeAltitudeMeters: Float = 0,
        hasAltimeterData: Bool = false
    ) {
        self.userAcceleration = userAcceleration
        self.gravity = gravity
        self.rotationRate = rotationRate
        self.relativeAltitudeMeters = relativeAltitudeMeters
        self.hasAltimeterData = hasAltimeterData
    }

    /// Magnitude of total acceleration (user + gravity) in g's. Near 0 during free fall.
    public var totalAccelerationG: Float {
        simd_length(userAcceleration + gravity)
    }
}
