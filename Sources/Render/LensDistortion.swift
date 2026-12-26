import Foundation
import Metal
import simd
import VRHandsCore

struct LensDistortionUniforms {
    var k1: Float
    var k2: Float
    var lensScale: Float
    var padding: Float
    var lensCenter: SIMD2<Float>
    var eyeIndex: Float
    var padding2: Float
}

/// Applies barrel distortion post-pass from offscreen stereo texture to each half of the screen.
public final class LensDistortion {
    private var pipelineState: MTLRenderPipelineState?

    public init(device: MTLDevice, library: MTLLibrary, pixelFormat: MTLPixelFormat) {
        let desc = MTLRenderPipelineDescriptor()
        desc.label = "LensDistortionPipeline"
        desc.vertexFunction = library.makeFunction(name: "lensVertex")
        desc.fragmentFunction = library.makeFunction(name: "lensFragment")
        desc.colorAttachments[0].pixelFormat = pixelFormat
        desc.depthAttachmentPixelFormat = .invalid
        self.pipelineState = try? device.makeRenderPipelineState(descriptor: desc)
    }

    public func encode(
        encoder: MTLRenderCommandEncoder,
        sourceTexture: MTLTexture,
        settings: StereoLensSettings,
        viewportSize: SIMD2<Float>
    ) {
        guard let pipelineState else { return }
        let halfW = Double(viewportSize.x * 0.5)
        let fullH = Double(viewportSize.y)

        encoder.setRenderPipelineState(pipelineState)
        encoder.setFragmentTexture(sourceTexture, index: 0)

        for eye in StereoEye.allCases {
            let vp = MTLViewport(
                originX: eye == .left ? 0 : halfW,
                originY: 0,
                width: halfW,
                height: fullH,
                znear: 0,
                zfar: 1
            )
            encoder.setViewport(vp)
            let centerX = eye == .left ? settings.lensCenterX : (1.0 - settings.lensCenterX)
            var uniforms = LensDistortionUniforms(
                k1: settings.k1,
                k2: settings.k2,
                lensScale: settings.lensScale,
                padding: 0,
                lensCenter: SIMD2<Float>(centerX, settings.lensCenterY),
                eyeIndex: Float(eye.rawValue),
                padding2: 0
            )
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<LensDistortionUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }
}
