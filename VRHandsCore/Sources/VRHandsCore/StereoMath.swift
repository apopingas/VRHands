import Foundation
import simd

public struct StereoLensSettings: Sendable, Equatable, Codable {
    public var ipdMeters: Float
    public var k1: Float
    public var k2: Float
    public var lensCenterX: Float
    public var lensCenterY: Float
    public var lensScale: Float
    public var internalResolutionScale: Float
    public var stereoEnabled: Bool

    public static let `default` = StereoLensSettings(
        ipdMeters: 0.063,
        k1: 0.22,
        k2: 0.14,
        lensCenterX: 0.5,
        lensCenterY: 0.5,
        lensScale: 0.92,
        internalResolutionScale: 1.0,
        stereoEnabled: true
    )

    public init(
        ipdMeters: Float = 0.063,
        k1: Float = 0.22,
        k2: Float = 0.14,
        lensCenterX: Float = 0.5,
        lensCenterY: Float = 0.5,
        lensScale: Float = 0.92,
        internalResolutionScale: Float = 1.0,
        stereoEnabled: Bool = true
    ) {
        self.ipdMeters = min(max(ipdMeters, 0.050), 0.075)
        self.k1 = min(max(k1, -0.5), 1.0)
        self.k2 = min(max(k2, -0.5), 1.0)
        self.lensCenterX = min(max(lensCenterX, 0.3), 0.7)
        self.lensCenterY = min(max(lensCenterY, 0.3), 0.7)
        self.lensScale = min(max(lensScale, 0.5), 1.3)
        self.internalResolutionScale = min(max(internalResolutionScale, 0.5), 1.0)
        self.stereoEnabled = stereoEnabled
    }
}

public enum StereoEye: Int, CaseIterable, Sendable {
    case left = 0
    case right = 1

    public var ipdSign: Float {
        self == .left ? -0.5 : 0.5
    }
}

public enum StereoMath {
    /// Computes the eye view matrix (inverse of head transform offset by ±IPD/2 along local X).
    public static func eyeViewMatrix(
        headTransform: simd_float4x4,
        eye: StereoEye,
        ipdMeters: Float
    ) -> simd_float4x4 {
        var eyeOffset = matrix_identity_float4x4
        eyeOffset.columns.3.x = eye.ipdSign * ipdMeters
        let eyeWorld = headTransform * eyeOffset
        return simd_inverse(eyeWorld)
    }

    /// Computes a perspective projection matrix from ARKit camera intrinsics matched to viewport aspect crop.
    public static func projectionMatrix(
        intrinsics: simd_float3x3,
        imageSize: SIMD2<Float>,
        viewportSize: SIMD2<Float>,
        zNear: Float = 0.05,
        zFar: Float = 100.0
    ) -> simd_float4x4 {
        let imgW = max(imageSize.x, 1)
        let imgH = max(imageSize.y, 1)
        let vpAspect = max(viewportSize.x, 1) / max(viewportSize.y, 1)
        let imgAspect = imgW / imgH

        var visibleW = imgW
        var visibleH = imgH
        if vpAspect > imgAspect {
            visibleH = imgW / vpAspect
        } else {
            visibleW = imgH * vpAspect
        }

        let fx = max(intrinsics.columns.0.x, 1)
        let fy = max(intrinsics.columns.1.y, 1)

        let scaleX = (2.0 * fx) / visibleW
        let scaleY = (2.0 * fy) / visibleH

        let range = zNear - zFar
        var m = simd_float4x4(0)
        m.columns.0 = SIMD4<Float>(scaleX, 0, 0, 0)
        m.columns.1 = SIMD4<Float>(0, scaleY, 0, 0)
        m.columns.2 = SIMD4<Float>(0, 0, (zFar + zNear) / range, -1)
        m.columns.3 = SIMD4<Float>(0, 0, (2.0 * zFar * zNear) / range, 0)
        return m
    }

    /// Applies radial barrel distortion (Brown-Conrady k1, k2) in eye-local [0,1] UV space.
    public static func distortUV(
        uv: SIMD2<Float>,
        center: SIMD2<Float>,
        scale: Float,
        k1: Float,
        k2: Float
    ) -> SIMD2<Float> {
        let d = (uv - center) / max(scale, 0.001)
        let r2 = simd_dot(d, d)
        let factor = 1.0 + k1 * r2 + k2 * r2 * r2
        return d * factor + center
    }

    /// Creates a model matrix for a translation + uniform scale.
    public static func modelMatrix(
        position: SIMD3<Float>,
        rotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
        scale: SIMD3<Float> = SIMD3<Float>(repeating: 1)
    ) -> simd_float4x4 {
        var m = simd_float4x4(rotation)
        m.columns.0 *= scale.x
        m.columns.1 *= scale.y
        m.columns.2 *= scale.z
        m.columns.3 = SIMD4<Float>(position.x, position.y, position.z, 1.0)
        return m
    }
}
