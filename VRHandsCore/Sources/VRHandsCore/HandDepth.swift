import Foundation
import simd

/// Monocular hand depth estimator using anatomical palm proportions and camera intrinsics.
public struct HandDepthEstimator: Sendable {
    /// Default wrist -> middleMCP distance in meters (~9 cm).
    public var wristToMiddleMCPMeters: Float
    /// Default indexMCP -> littleMCP palm width in meters (~7 cm).
    public var indexToLittleMCPMeters: Float
    /// Scale factor updated by 40 cm open-hand calibration.
    public var calibrationScale: Float = 1.0
    public var minDepthMeters: Float = 0.12
    public var maxDepthMeters: Float = 2.0

    public init(
        wristToMiddleMCPMeters: Float = 0.09,
        indexToLittleMCPMeters: Float = 0.07
    ) {
        self.wristToMiddleMCPMeters = wristToMiddleMCPMeters
        self.indexToLittleMCPMeters = indexToLittleMCPMeters
    }

    /// Calibrates hand scale assuming an open palm held at `knownDistanceMeters` (default 0.40 m).
    @discardableResult
    public mutating func calibrate(
        skeleton: HandSkeleton2D,
        fx: Float,
        imageSize: SIMD2<Float>,
        knownDistanceMeters: Float = 0.40
    ) -> Bool {
        guard let rawZ = estimateDepth(
            skeleton: skeleton,
            fx: fx,
            imageSize: imageSize,
            applyCalibration: false
        ), rawZ > 0.05 else {
            return false
        }
        let ratio = knownDistanceMeters / rawZ
        guard ratio.isFinite, ratio > 0.4, ratio < 2.5 else {
            return false
        }
        calibrationScale = ratio
        return true
    }

    /// Computes Z = fx * realLength / pixelLength for both palm axes and picks the smaller estimate
    /// because foreshortening from hand tilt only makes pixel lengths smaller (inflating Z).
    public func estimateDepth(
        skeleton: HandSkeleton2D,
        fx: Float,
        imageSize: SIMD2<Float>,
        applyCalibration: Bool = true
    ) -> Float? {
        let scale = applyCalibration ? calibrationScale : 1.0
        var candidates: [Float] = []

        if let wrist = skeleton.validJoint(.wrist),
           let middleMCP = skeleton.validJoint(.middleMCP) {
            let p1 = wrist.position * imageSize
            let p2 = middleMCP.position * imageSize
            let pxLen = simd_distance(p1, p2)
            if pxLen > 4.0 {
                candidates.append((fx * wristToMiddleMCPMeters * scale) / pxLen)
            }
        }

        if let indexMCP = skeleton.validJoint(.indexMCP),
           let littleMCP = skeleton.validJoint(.littleMCP) {
            let p1 = indexMCP.position * imageSize
            let p2 = littleMCP.position * imageSize
            let pxLen = simd_distance(p1, p2)
            if pxLen > 4.0 {
                candidates.append((fx * indexToLittleMCPMeters * scale) / pxLen)
            }
        }

        guard let minZ = candidates.min(), minZ.isFinite else {
            return nil
        }
        return min(max(minZ, minDepthMeters), maxDepthMeters)
    }

    /// Estimates palm size in normalized image units (fallback used by pinch ratio).
    public static func palmSizeNormalized(skeleton: HandSkeleton2D) -> Float? {
        var sizes: [Float] = []
        if let w = skeleton.validJoint(.wrist), let m = skeleton.validJoint(.middleMCP) {
            sizes.append(simd_distance(w.position, m.position))
        }
        if let i = skeleton.validJoint(.indexMCP), let l = skeleton.validJoint(.littleMCP) {
            sizes.append(simd_distance(i.position, l.position))
        }
        return sizes.max()
    }

    /// Checks whether the palm normal points roughly toward the camera (heuristic from 2D winding of wrist/indexMCP/littleMCP).
    public static func isPalmFacingCamera(skeleton: HandSkeleton2D) -> Bool {
        guard let wrist = skeleton.validJoint(.wrist),
              let indexMCP = skeleton.validJoint(.indexMCP),
              let littleMCP = skeleton.validJoint(.littleMCP) else {
            return false
        }
        let v1 = indexMCP.position - wrist.position
        let v2 = littleMCP.position - wrist.position
        let crossZ = v1.x * v2.y - v1.y * v2.x
        let area = abs(crossZ)
        // Require a clearly open, roughly front-facing palm triangle.
        guard area > 0.002 else { return false }
        switch skeleton.chirality {
        case .right:
            return crossZ > 0
        case .left:
            return crossZ < 0
        case .unknown:
            return true
        }
    }

    /// Unprojects all valid 2D joints into world coordinates using camera intrinsics and camera transform.
    public func unprojectToWorld(
        skeleton: HandSkeleton2D,
        intrinsics: simd_float3x3,
        cameraTransform: simd_float4x4,
        imageSize: SIMD2<Int>
    ) -> HandSkeleton3D? {
        let sizeF = SIMD2<Float>(Float(max(imageSize.x, 1)), Float(max(imageSize.y, 1)))
        let fx = intrinsics.columns.0.x
        let fy = intrinsics.columns.1.y
        let cx = intrinsics.columns.2.x
        let cy = intrinsics.columns.2.y

        guard fx > 1, fy > 1 else { return nil }
        guard let depthZ = estimateDepth(skeleton: skeleton, fx: fx, imageSize: sizeF) else {
            return nil
        }

        var joints3D: [HandJointName: SIMD3<Float>] = [:]
        joints3D.reserveCapacity(skeleton.joints.count)

        for (name, joint) in skeleton.joints where joint.isValid() {
            let u = joint.position.x * sizeF.x
            let v = joint.position.y * sizeF.y
            // Camera space: +X right, +Y up, -Z forward.
            let xCam = ((u - cx) / fx) * depthZ
            let yCam = -((v - cy) / fy) * depthZ
            let localPoint = SIMD4<Float>(xCam, yCam, -depthZ, 1.0)
            let worldPoint = cameraTransform * localPoint
            joints3D[name] = SIMD3<Float>(worldPoint.x, worldPoint.y, worldPoint.z)
        }

        return HandSkeleton3D(
            chirality: skeleton.chirality,
            joints: joints3D,
            confidence: skeleton.averageConfidence,
            timestamp: skeleton.timestamp,
            estimatedDepthMeters: depthZ,
            isPalmFacingCamera: Self.isPalmFacingCamera(skeleton: skeleton)
        )
    }
}
