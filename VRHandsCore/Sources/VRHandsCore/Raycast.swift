import Foundation
import simd

public struct Ray3D: Sendable, Equatable {
    public var origin: SIMD3<Float>
    public var direction: SIMD3<Float>

    public init(origin: SIMD3<Float>, direction: SIMD3<Float>) {
        self.origin = origin
        let len = simd_length(direction)
        self.direction = len > 1e-6 ? direction / len : SIMD3<Float>(0, 0, -1)
    }
}

public struct RayPlaneHit: Sendable, Equatable {
    public var distance: Float
    public var worldPoint: SIMD3<Float>
    /// Local UV coordinates with origin top-left: u in [0,1] left-to-right, v in [0,1] top-to-bottom.
    public var uv: SIMD2<Float>
}

public enum RaycastMath {
    /// Intersects a 3D ray with a finite rectangular plane defined by its center, orthonormal basis, and size.
    public static func intersectQuad(
        ray: Ray3D,
        center: SIMD3<Float>,
        right: SIMD3<Float>,
        up: SIMD3<Float>,
        width: Float,
        height: Float
    ) -> RayPlaneHit? {
        let normal = simd_normalize(simd_cross(right, up))
        let denom = simd_dot(normal, ray.direction)
        guard abs(denom) > 1e-5 else { return nil }

        let t = simd_dot(center - ray.origin, normal) / denom
        guard t > 0.05 else { return nil }

        let hitPoint = ray.origin + ray.direction * t
        let offset = hitPoint - center
        let localX = simd_dot(offset, right)
        let localY = simd_dot(offset, up)

        let halfW = width * 0.5
        let halfH = height * 0.5
        guard abs(localX) <= halfW, abs(localY) <= halfH else { return nil }

        let u = (localX / max(width, 1e-5)) + 0.5
        let v = 0.5 - (localY / max(height, 1e-5))
        return RayPlaneHit(distance: t, worldPoint: hitPoint, uv: SIMD2<Float>(u, v))
    }

    /// Computes a ray starting at the head center passing through a world-space pinch point.
    public static func headToPinchRay(
        headPosition: SIMD3<Float>,
        pinchWorldPoint: SIMD3<Float>
    ) -> Ray3D {
        Ray3D(origin: headPosition, direction: pinchWorldPoint - headPosition)
    }
}
