import CoreVideo
import Foundation
import Metal
import simd

struct PassthroughUniforms {
    var uvScale: SIMD2<Float>
    var uvOffset: SIMD2<Float>
}

/// Converts ARKit CVPixelBuffer (YCbCr bi-planar) directly to Metal textures via CVMetalTextureCache without CPU copies.
public final class Passthrough {
    private var textureCache: CVMetalTextureCache?
    private var pipelineState: MTLRenderPipelineState?
    private var yTextureRef: CVMetalTexture?
    private var cbcrTextureRef: CVMetalTexture?

    public init(device: MTLDevice, library: MTLLibrary, pixelFormat: MTLPixelFormat) {
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache)

        let desc = MTLRenderPipelineDescriptor()
        desc.label = "PassthroughPipeline"
        desc.vertexFunction = library.makeFunction(name: "passthroughVertex")
        desc.fragmentFunction = library.makeFunction(name: "passthroughFragment")
        desc.colorAttachments[0].pixelFormat = pixelFormat
        desc.depthAttachmentPixelFormat = .invalid

        pipelineState = try? device.makeRenderPipelineState(descriptor: desc)
    }

    public func updateTextures(from pixelBuffer: CVPixelBuffer) -> (y: MTLTexture, cbcr: MTLTexture)? {
        guard let cache = textureCache else { return nil }
        guard CVPixelBufferGetPlaneCount(pixelBuffer) >= 2 else { return nil }

        let yWidth = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let yHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        var yRef: CVMetalTexture?
        let yStatus = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            cache,
            pixelBuffer,
            nil,
            .r8Unorm,
            yWidth,
            yHeight,
            0,
            &yRef
        )

        let cWidth = CVPixelBufferGetWidthOfPlane(pixelBuffer, 1)
        let cHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, 1)
        var cRef: CVMetalTexture?
        let cStatus = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            cache,
            pixelBuffer,
            nil,
            .rg8Unorm,
            cWidth,
            cHeight,
            1,
            &cRef
        )

        guard yStatus == kCVReturnSuccess,
              cStatus == kCVReturnSuccess,
              let yRef, let cRef,
              let yTex = CVMetalTextureGetTexture(yRef),
              let cTex = CVMetalTextureGetTexture(cRef) else {
            return nil
        }

        // Retain CVMetalTexture references until the next frame draw completes.
        yTextureRef = yRef
        cbcrTextureRef = cRef
        return (yTex, cTex)
    }

    public func encode(
        encoder: MTLRenderCommandEncoder,
        pixelBuffer: CVPixelBuffer,
        imageSize: SIMD2<Int>,
        viewportSize: SIMD2<Float>
    ) {
        guard let pipelineState,
              let textures = updateTextures(from: pixelBuffer) else {
            return
        }

        let imgAspect = Float(max(imageSize.x, 1)) / Float(max(imageSize.y, 1))
        let vpAspect = max(viewportSize.x, 1) / max(viewportSize.y, 1)
        var uvScale = SIMD2<Float>(1, 1)
        if vpAspect > imgAspect {
            uvScale.y = imgAspect / vpAspect
        } else {
            uvScale.x = vpAspect / imgAspect
        }

        var uniforms = PassthroughUniforms(uvScale: uvScale, uvOffset: .zero)

        encoder.setRenderPipelineState(pipelineState)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<PassthroughUniforms>.stride, index: 0)
        encoder.setFragmentTexture(textures.y, index: 0)
        encoder.setFragmentTexture(textures.cbcr, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }
}
