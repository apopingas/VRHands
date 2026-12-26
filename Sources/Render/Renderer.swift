import Foundation
import Metal
import MetalKit
import os
import simd
import VRHandsCore

private struct OverlayVertex {
    var positionNDC: SIMD2<Float>
    var color: SIMD4<Float>
    var pointSize: Float
}

private struct ColorVertex {
    var position: SIMD3<Float>
    var color: SIMD4<Float>
}

private struct QuadVertex {
    var position: SIMD3<Float>
    var texCoord: SIMD2<Float>
}

private struct SceneUniforms {
    var mvp: simd_float4x4
}

private let maxOverlayVertices = 512
private let maxFramesInFlight = 3

public final class Renderer: NSObject, MTKViewDelegate {
    private let logger = Logger(subsystem: "com.ejemplo.vrhands", category: "Renderer")
    public let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let passthrough: Passthrough
    private let lensDistortion: LensDistortion
    private let pointPipeline: MTLRenderPipelineState?
    private let linePipeline: MTLRenderPipelineState?
    private let color3DPipeline: MTLRenderPipelineState?
    private let color3DOffscreenPipeline: MTLRenderPipelineState?
    private let quad3DPipeline: MTLRenderPipelineState?
    private let quad3DOffscreenPipeline: MTLRenderPipelineState?
    private let depthState: MTLDepthStencilState?
    private let inFlightSemaphore = DispatchSemaphore(value: maxFramesInFlight)

    private var overlayBuffers: [MTLBuffer] = []
    private var cubeBuffer: MTLBuffer?
    private var quadBuffer: MTLBuffer?
    private var cursorBuffer: MTLBuffer?
    private var currentBufferIndex = 0

    // Offscreen stereo eye atlas (side-by-side) + depth texture
    private var eyeAtlasTexture: MTLTexture?
    private var eyeDepthTexture: MTLTexture?
    private var atlasSize = SIMD2<Int>(0, 0)

    private let arManager: ARSessionManager
    private let handTracker: HandTracker
    public let stereoSettings: StereoCameraSettingsStore
    public let windowManager: WindowManager

    private var testCubePosition = SIMD3<Float>(0, 0, -1.2)
    private var testCubeAnchored = false
    public var showTestCube = true
    public var onFrameTick: ((HeadPose, MotionTelemetry, TimeInterval) -> Void)?
    public var currentBodyState: String = "standing"

    private var lastFrameTime: CFTimeInterval = 0
    private var smoothedFPS: Double = 60.0
    public var onMetricsUpdate: ((DebugSnapshot) -> Void)?
    private var metricsAccumulator: Double = 0

    @MainActor
    public init?(
        metalView: MTKView,
        arManager: ARSessionManager,
        handTracker: HandTracker,
        stereoSettings: StereoCameraSettingsStore,
        windowManager: WindowManager
    ) {
        guard let device = metalView.device ?? MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else {
            return nil
        }

        self.device = device
        self.commandQueue = commandQueue
        self.arManager = arManager
        self.handTracker = handTracker
        self.stereoSettings = stereoSettings
        self.windowManager = windowManager

        metalView.device = device
        metalView.colorPixelFormat = .bgra8Unorm
        metalView.depthStencilPixelFormat = .invalid
        metalView.framebufferOnly = true
        metalView.preferredFramesPerSecond = 60
        metalView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        self.passthrough = Passthrough(device: device, library: library, pixelFormat: metalView.colorPixelFormat)
        self.lensDistortion = LensDistortion(device: device, library: library, pixelFormat: metalView.colorPixelFormat)

        let pointDesc = MTLRenderPipelineDescriptor()
        pointDesc.label = "HandPointPipeline"
        pointDesc.vertexFunction = library.makeFunction(name: "overlayVertex")
        pointDesc.fragmentFunction = library.makeFunction(name: "overlayPointFragment")
        pointDesc.colorAttachments[0].pixelFormat = metalView.colorPixelFormat
        pointDesc.colorAttachments[0].isBlendingEnabled = true
        pointDesc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        pointDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        self.pointPipeline = try? device.makeRenderPipelineState(descriptor: pointDesc)

        let lineDesc = MTLRenderPipelineDescriptor()
        lineDesc.label = "HandLinePipeline"
        lineDesc.vertexFunction = library.makeFunction(name: "overlayVertex")
        lineDesc.fragmentFunction = library.makeFunction(name: "overlayLineFragment")
        lineDesc.colorAttachments[0].pixelFormat = metalView.colorPixelFormat
        lineDesc.colorAttachments[0].isBlendingEnabled = true
        lineDesc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        lineDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        self.linePipeline = try? device.makeRenderPipelineState(descriptor: lineDesc)

        let c3dDesc = MTLRenderPipelineDescriptor()
        c3dDesc.label = "Color3DPipeline"
        c3dDesc.vertexFunction = library.makeFunction(name: "color3DVertex")
        c3dDesc.fragmentFunction = library.makeFunction(name: "color3DFragment")
        c3dDesc.colorAttachments[0].pixelFormat = metalView.colorPixelFormat
        c3dDesc.colorAttachments[0].isBlendingEnabled = true
        c3dDesc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        c3dDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        self.color3DPipeline = try? device.makeRenderPipelineState(descriptor: c3dDesc)
        c3dDesc.depthAttachmentPixelFormat = .depth32Float
        self.color3DOffscreenPipeline = try? device.makeRenderPipelineState(descriptor: c3dDesc)

        let q3dDesc = MTLRenderPipelineDescriptor()
        q3dDesc.label = "Quad3DPipeline"
        q3dDesc.vertexFunction = library.makeFunction(name: "quad3DVertex")
        q3dDesc.fragmentFunction = library.makeFunction(name: "quad3DFragment")
        q3dDesc.colorAttachments[0].pixelFormat = metalView.colorPixelFormat
        q3dDesc.colorAttachments[0].isBlendingEnabled = true
        q3dDesc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        q3dDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        self.quad3DPipeline = try? device.makeRenderPipelineState(descriptor: q3dDesc)
        q3dDesc.depthAttachmentPixelFormat = .depth32Float
        self.quad3DOffscreenPipeline = try? device.makeRenderPipelineState(descriptor: q3dDesc)

        let depthDesc = MTLDepthStencilDescriptor()
        depthDesc.depthCompareFunction = .less
        depthDesc.isDepthWriteEnabled = true
        self.depthState = device.makeDepthStencilState(descriptor: depthDesc)

        let bufferSize = MemoryLayout<OverlayVertex>.stride * maxOverlayVertices
        for _ in 0..<maxFramesInFlight {
            if let buf = device.makeBuffer(length: bufferSize, options: .storageModeShared) {
                overlayBuffers.append(buf)
            }
        }

        let cubeVerts = Self.makeCubeVertices(halfSize: 0.09)
        self.cubeBuffer = device.makeBuffer(
            bytes: cubeVerts,
            length: MemoryLayout<ColorVertex>.stride * cubeVerts.count,
            options: .storageModeShared
        )

        let quadVerts: [QuadVertex] = [
            QuadVertex(position: SIMD3<Float>(-0.5, -0.5, 0), texCoord: SIMD2<Float>(0, 1)),
            QuadVertex(position: SIMD3<Float>( 0.5, -0.5, 0), texCoord: SIMD2<Float>(1, 1)),
            QuadVertex(position: SIMD3<Float>(-0.5,  0.5, 0), texCoord: SIMD2<Float>(0, 0)),
            QuadVertex(position: SIMD3<Float>( 0.5,  0.5, 0), texCoord: SIMD2<Float>(1, 0))
        ]
        self.quadBuffer = device.makeBuffer(
            bytes: quadVerts,
            length: MemoryLayout<QuadVertex>.stride * quadVerts.count,
            options: .storageModeShared
        )

        let cursorVerts = Self.makeCubeVertices(halfSize: 0.012, solidColor: SIMD4<Float>(1.0, 0.95, 0.2, 1.0))
        self.cursorBuffer = device.makeBuffer(
            bytes: cursorVerts,
            length: MemoryLayout<ColorVertex>.stride * cursorVerts.count,
            options: .storageModeShared
        )

        super.init()
    }

    public func anchorTestCubeInFrontOfHead() {
        let pose = arManager.currentHeadPose()
        testCubePosition = pose.position + pose.forward * 1.2
        testCubeAnchored = true
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    private func ensureOffscreenAtlas(width: Int, height: Int) {
        let w = max(64, width)
        let h = max(64, height)
        if atlasSize.x == w && atlasSize.y == h && eyeAtlasTexture != nil && eyeDepthTexture != nil {
            return
        }
        let colorDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: w,
            height: h,
            mipmapped: false
        )
        colorDesc.usage = [.renderTarget, .shaderRead]
        colorDesc.storageMode = .private
        eyeAtlasTexture = device.makeTexture(descriptor: colorDesc)

        let depthDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float,
            width: w,
            height: h,
            mipmapped: false
        )
        depthDesc.usage = [.renderTarget]
        depthDesc.storageMode = .private
        eyeDepthTexture = device.makeTexture(descriptor: depthDesc)
        atlasSize = SIMD2<Int>(w, h)
    }

    public func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        if lastFrameTime > 0 {
            let dt = now - lastFrameTime
            if dt > 0 {
                let instFPS = 1.0 / dt
                smoothedFPS = smoothedFPS * 0.9 + instFPS * 0.1
            }
            metricsAccumulator += dt
        }
        lastFrameTime = now

        _ = inFlightSemaphore.wait(timeout: .now() + 0.05)

        guard let screenDesc = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            inFlightSemaphore.signal()
            return
        }

        let semaphore = inFlightSemaphore
        commandBuffer.addCompletedHandler { _ in
            semaphore.signal()
        }

        let drawableSize = SIMD2<Float>(Float(view.drawableSize.width), Float(view.drawableSize.height))
        let frame = arManager.currentFrame()
        let pose = arManager.currentHeadPose()
        let motion = arManager.currentMotionTelemetry()
        let handOut = handTracker.currentOutput()
        let settings = stereoSettings.get()

        windowManager.updatePointer(headPose: pose, hand3D: handOut.hands3D.first)
        onFrameTick?(pose, motion, now)

        if !testCubeAnchored && pose.trackingHealth.isUsablePosition {
            testCubePosition = pose.position + pose.forward * 1.2
            testCubeAnchored = true
        }

        let windows = windowManager.allVisibleWindows()

        if settings.stereoEnabled {
            let scale = settings.internalResolutionScale
            let atlasW = Int(drawableSize.x * scale)
            let atlasH = Int(drawableSize.y * scale)
            ensureOffscreenAtlas(width: atlasW, height: atlasH)

            if let eyeAtlas = eyeAtlasTexture, let eyeDepth = eyeDepthTexture {
                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = eyeAtlas
                pass.colorAttachments[0].loadAction = .clear
                pass.colorAttachments[0].storeAction = .store
                pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
                pass.depthAttachment.texture = eyeDepth
                pass.depthAttachment.loadAction = .clear
                pass.depthAttachment.storeAction = .dontCare
                pass.depthAttachment.clearDepth = 1.0

                if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) {
                    let halfW = Float(atlasW) * 0.5
                    let fullH = Float(atlasH)
                    let eyeSize = SIMD2<Float>(halfW, fullH)

                    for eye in StereoEye.allCases {
                        let vp = MTLViewport(
                            originX: eye == .left ? 0 : Double(halfW),
                            originY: 0,
                            width: Double(halfW),
                            height: Double(fullH),
                            znear: 0,
                            zfar: 1
                        )
                        encoder.setViewport(vp)

                        if let frame {
                            passthrough.encode(
                                encoder: encoder,
                                pixelBuffer: frame.pixelBuffer,
                                imageSize: frame.imageResolution,
                                viewportSize: eyeSize
                            )
                        }

                        let viewMat = StereoMath.eyeViewMatrix(
                            headTransform: pose.transform,
                            eye: eye,
                            ipdMeters: settings.ipdMeters
                        )
                        let projMat = StereoMath.projectionMatrix(
                            intrinsics: pose.intrinsics,
                            imageSize: SIMD2<Float>(Float(pose.imageResolution.x), Float(pose.imageResolution.y)),
                            viewportSize: eyeSize
                        )
                        let vpMat = projMat * viewMat

                        if showTestCube && windows.isEmpty {
                            encodeTestCube(encoder: encoder, viewProjection: vpMat, pipeline: color3DOffscreenPipeline, useDepth: true)
                        }
                        encodeWindows(encoder: encoder, windows: windows, viewProjection: vpMat, quadPipeline: quad3DOffscreenPipeline, cursorPipeline: color3DOffscreenPipeline, useDepth: true)

                        // Draw hands on top of windows.
                        if let frame {
                            encodeHands(encoder: encoder, hands: handOut.hands2D, handOut: handOut, imageSize: frame.imageResolution, viewportSize: eyeSize)
                        }
                    }
                    encoder.endEncoding()
                }

                if let screenEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: screenDesc) {
                    lensDistortion.encode(encoder: screenEncoder, sourceTexture: eyeAtlas, settings: settings, viewportSize: drawableSize)
                    screenEncoder.endEncoding()
                }
            }
        } else {
            if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: screenDesc) {
                if let frame {
                    passthrough.encode(encoder: encoder, pixelBuffer: frame.pixelBuffer, imageSize: frame.imageResolution, viewportSize: drawableSize)
                }
                let viewMat = simd_inverse(pose.transform)
                let projMat = StereoMath.projectionMatrix(
                    intrinsics: pose.intrinsics,
                    imageSize: SIMD2<Float>(Float(pose.imageResolution.x), Float(pose.imageResolution.y)),
                    viewportSize: drawableSize
                )
                let vpMat = projMat * viewMat
                if showTestCube && windows.isEmpty {
                    encodeTestCube(encoder: encoder, viewProjection: vpMat, pipeline: color3DPipeline, useDepth: false)
                }
                encodeWindows(encoder: encoder, windows: windows, viewProjection: vpMat, quadPipeline: quad3DPipeline, cursorPipeline: color3DPipeline, useDepth: false)
                if let frame {
                    encodeHands(encoder: encoder, hands: handOut.hands2D, handOut: handOut, imageSize: frame.imageResolution, viewportSize: drawableSize)
                }
                encoder.endEncoding()
            }
        }

        commandBuffer.present(drawable)
        commandBuffer.commit()

        if metricsAccumulator >= 0.1 {
            metricsAccumulator = 0
            let thermal = Self.thermalName(ProcessInfo.processInfo.thermalState)
            let depth = handOut.hands3D.first?.estimatedDepthMeters ?? 0
            let snap = DebugSnapshot(
                fps: smoothedFPS,
                visionLatencyMs: handOut.latencyMs,
                handCount: handOut.hands2D.count,
                handConfidence: handOut.averageConfidence,
                thermalState: thermal,
                trackingStatus: pose.trackingHealth.userMessage ?? "OK",
                accelG: motion.totalAccelerationG,
                gyroRadS: motion.rotationRate,
                relativeAltitudeM: motion.relativeAltitudeMeters,
                bodyState: currentBodyState,
                headHeightM: pose.position.y,
                handDepthM: depth
            )
            DispatchQueue.main.async { [weak self] in
                self?.onMetricsUpdate?(snap)
            }
        }
    }

    private func encodeWindows(
        encoder: MTLRenderCommandEncoder,
        windows: [Window3D],
        viewProjection: simd_float4x4,
        quadPipeline: MTLRenderPipelineState?,
        cursorPipeline: MTLRenderPipelineState?,
        useDepth: Bool
    ) {
        guard !windows.isEmpty, let quadPipeline, let quadBuffer else { return }
        if useDepth, let depthState {
            encoder.setDepthStencilState(depthState)
        }

        for win in windows {
            guard let tex = win.texture else { continue }
            var uniforms = SceneUniforms(mvp: viewProjection * win.modelMatrix)
            encoder.setRenderPipelineState(quadPipeline)
            encoder.setVertexBuffer(quadBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 1)
            encoder.setFragmentTexture(tex, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

            if let uv = win.cursorUV, let cursorPipeline, let cursorBuffer {
                let localX = (uv.x - 0.5) * win.width
                let localY = (0.5 - uv.y) * win.height
                let worldCursor = win.position + win.right * localX + win.up * localY + simd_normalize(simd_cross(win.right, win.up)) * 0.015
                var cUniforms = SceneUniforms(mvp: viewProjection * StereoMath.modelMatrix(position: worldCursor))
                encoder.setRenderPipelineState(cursorPipeline)
                encoder.setVertexBuffer(cursorBuffer, offset: 0, index: 0)
                encoder.setVertexBytes(&cUniforms, length: MemoryLayout<SceneUniforms>.stride, index: 1)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36)
            }
        }
    }

    private func encodeTestCube(
        encoder: MTLRenderCommandEncoder,
        viewProjection: simd_float4x4,
        pipeline: MTLRenderPipelineState?,
        useDepth: Bool
    ) {
        guard let pipeline, let cubeBuffer else { return }
        if useDepth, let depthState {
            encoder.setDepthStencilState(depthState)
        }
        let model = StereoMath.modelMatrix(position: testCubePosition)
        var uniforms = SceneUniforms(mvp: viewProjection * model)
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(cubeBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36)
    }

    private func encodeHands(
        encoder: MTLRenderCommandEncoder,
        hands: [HandSkeleton2D],
        handOut: HandTrackingOutput,
        imageSize: SIMD2<Int>,
        viewportSize: SIMD2<Float>
    ) {
        guard !hands.isEmpty,
              currentBufferIndex < overlayBuffers.count,
              let linePipeline,
              let pointPipeline else {
            return
        }

        let buffer = overlayBuffers[currentBufferIndex]
        currentBufferIndex = (currentBufferIndex + 1) % overlayBuffers.count
        let ptr = buffer.contents().bindMemory(to: OverlayVertex.self, capacity: maxOverlayVertices)

        let imgAspect = Float(max(imageSize.x, 1)) / Float(max(imageSize.y, 1))
        let vpAspect = max(viewportSize.x, 1) / max(viewportSize.y, 1)
        var uvScale = SIMD2<Float>(1, 1)
        if vpAspect > imgAspect {
            uvScale.y = imgAspect / vpAspect
        } else {
            uvScale.x = vpAspect / imgAspect
        }

        func toNDC(_ p: SIMD2<Float>) -> SIMD2<Float> {
            let viewU = (p.x - 0.5) / uvScale.x + 0.5
            let viewV = (p.y - 0.5) / uvScale.y + 0.5
            return SIMD2<Float>(viewU * 2.0 - 1.0, 1.0 - viewV * 2.0)
        }

        var lineCount = 0
        for hand in hands {
            let isPinching = hand.chirality == .left ? handOut.leftPinch.isPinching : handOut.rightPinch.isPinching
            let boneColor: SIMD4<Float> = isPinching
                ? SIMD4<Float>(1.0, 0.35, 0.1, 0.95)
                : (hand.chirality == .left
                    ? SIMD4<Float>(0.2, 0.85, 1.0, 0.9)
                    : SIMD4<Float>(0.3, 1.0, 0.55, 0.9))
            for (aName, bName) in handBoneConnections {
                guard lineCount + 2 <= maxOverlayVertices,
                      let a = hand.joints[aName],
                      let b = hand.joints[bName] else {
                    continue
                }
                ptr[lineCount] = OverlayVertex(positionNDC: toNDC(a.position), color: boneColor, pointSize: 1)
                ptr[lineCount + 1] = OverlayVertex(positionNDC: toNDC(b.position), color: boneColor, pointSize: 1)
                lineCount += 2
            }
        }

        let pointStart = lineCount
        var pointCount = 0
        for hand in hands {
            let isPinching = hand.chirality == .left ? handOut.leftPinch.isPinching : handOut.rightPinch.isPinching
            for (name, joint) in hand.joints {
                guard pointStart + pointCount < maxOverlayVertices else { break }
                let isTip = (name == .thumbTip || name == .indexTip)
                let size: Float = isTip ? (isPinching ? 24.0 : 18.0) : 12.0
                let color = (isTip && isPinching)
                    ? SIMD4<Float>(1.0, 0.2, 0.6, 1.0)
                    : SIMD4<Float>(1.0, 0.95, 0.3, 1.0)
                ptr[pointStart + pointCount] = OverlayVertex(
                    positionNDC: toNDC(joint.position),
                    color: color,
                    pointSize: size
                )
                pointCount += 1
            }
        }

        if lineCount > 0 {
            encoder.setRenderPipelineState(linePipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: lineCount)
        }

        if pointCount > 0 {
            encoder.setRenderPipelineState(pointPipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .point, vertexStart: pointStart, vertexCount: pointCount)
        }
    }

    private static func makeCubeVertices(halfSize s: Float, solidColor: SIMD4<Float>? = nil) -> [ColorVertex] {
        let p0 = SIMD3<Float>(-s, -s,  s)
        let p1 = SIMD3<Float>( s, -s,  s)
        let p2 = SIMD3<Float>( s,  s,  s)
        let p3 = SIMD3<Float>(-s,  s,  s)
        let p4 = SIMD3<Float>(-s, -s, -s)
        let p5 = SIMD3<Float>( s, -s, -s)
        let p6 = SIMD3<Float>( s,  s, -s)
        let p7 = SIMD3<Float>(-s,  s, -s)

        func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, _ col: SIMD4<Float>) -> [ColorVertex] {
            let useCol = solidColor ?? col
            return [
                ColorVertex(position: a, color: useCol),
                ColorVertex(position: b, color: useCol),
                ColorVertex(position: c, color: useCol),
                ColorVertex(position: a, color: useCol),
                ColorVertex(position: c, color: useCol),
                ColorVertex(position: d, color: useCol)
            ]
        }

        return quad(p0, p1, p2, p3, SIMD4<Float>(0.2, 0.75, 1.0, 0.92))
             + quad(p5, p4, p7, p6, SIMD4<Float>(1.0, 0.45, 0.2, 0.92))
             + quad(p4, p0, p3, p7, SIMD4<Float>(0.25, 0.95, 0.55, 0.92))
             + quad(p1, p5, p6, p2, SIMD4<Float>(0.95, 0.3, 0.65, 0.92))
             + quad(p3, p2, p6, p7, SIMD4<Float>(1.0, 0.9, 0.25, 0.92))
             + quad(p4, p5, p1, p0, SIMD4<Float>(0.6, 0.35, 1.0, 0.92))
    }

    private static func thermalName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }
}
