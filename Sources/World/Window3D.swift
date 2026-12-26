import CoreGraphics
import Foundation
import Metal
import simd
import VRHandsCore

public enum WindowAppKind: String, Sendable, CaseIterable {
    case browser
    case clock
    case settings
    case keyboard
    case menu
}

public final class Window3D: Identifiable, @unchecked Sendable {
    public let id = UUID()
    public let kind: WindowAppKind
    public var title: String
    public var position: SIMD3<Float>
    public var rotation: simd_quatf
    public var width: Float
    public var height: Float
    public var texture: MTLTexture?
    public var cursorUV: SIMD2<Float>?
    public var isFocused = false

    public var right: SIMD3<Float> {
        simd_normalize(rotation.act(SIMD3<Float>(1, 0, 0)))
    }

    public var up: SIMD3<Float> {
        simd_normalize(rotation.act(SIMD3<Float>(0, 1, 0)))
    }

    public var modelMatrix: simd_float4x4 {
        StereoMath.modelMatrix(
            position: position,
            rotation: rotation,
            scale: SIMD3<Float>(width, height, 1)
        )
    }

    public init(
        kind: WindowAppKind,
        title: String,
        position: SIMD3<Float>,
        rotation: simd_quatf,
        width: Float,
        height: Float
    ) {
        self.kind = kind
        self.title = title
        self.position = position
        self.rotation = rotation
        self.width = width
        self.height = height
    }

    /// Returns true if UV falls in the top close button region (top-right).
    public func isCloseButtonHit(uv: SIMD2<Float>) -> Bool {
        uv.y <= 0.12 && uv.x >= 0.88
    }

    /// Returns true if UV falls in the top draggable title bar.
    public func isTitleBarHit(uv: SIMD2<Float>) -> Bool {
        uv.y <= 0.12 && uv.x < 0.88
    }

    /// Applies a uniform scale delta clamped to comfortable viewing bounds.
    public func resize(by scaleDelta: Float) {
        let clampedW = min(max(width * scaleDelta, 0.35), 1.6)
        let aspect = height / max(width, 1e-4)
        width = clampedW
        height = clampedW * aspect
    }

    /// Orients the window so its front (+Z) faces the given head position upright.
    public func faceHead(_ headPosition: SIMD3<Float>) {
        var dir = headPosition - position
        dir.y = 0
        if simd_length_squared(dir) < 1e-5 { return }
        let angle = atan2(dir.x, dir.z)
        rotation = simd_quatf(angle: angle, axis: SIMD3<Float>(0, 1, 0))
    }
}
