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

private let maxOverlayVertices = 512
private let maxFramesInFlight = 3

public final class Renderer: NSObject, MTKViewDelegate {
    private let logger = Logger(subsystem: "com.ejemplo.vrhands", category: "Renderer")
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let passthrough: Passthrough
    private let pointPipeline: MTLRenderPipelineState?
    private let linePipeline: MTLRenderPipelineState?
    private let inFlightSemaphore = DispatchSemaphore(value: maxFramesInFlight)

    private var overlayBuffers: [MTLBuffer] = []
    private var currentBufferIndex = 0

    private let arManager: ARSessionManager
    private let handTracker: HandTracker

    private var lastFrameTime: CFTimeInterval = 0
    private var smoothedFPS: Double = 60.0
    public var onMetricsUpdate: ((DebugSnapshot) -> Void)?
    private var metricsAccumulator: Double = 0

    @MainActor
    public init?(
        metalView: MTKView,
        arManager: ARSessionManager,
        handTracker: HandTracker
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

        metalView.device = device
        metalView.colorPixelFormat = .bgra8Unorm
        metalView.depthStencilPixelFormat = .invalid
        metalView.framebufferOnly = true
        metalView.preferredFramesPerSecond = 60
        metalView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        self.passthrough = Passthrough(
            device: device,
            library: library,
            pixelFormat: metalView.colorPixelFormat
        )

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

        let bufferSize = MemoryLayout<OverlayVertex>.stride * maxOverlayVertices
        for _ in 0..<maxFramesInFlight {
            if let buf = device.makeBuffer(length: bufferSize, options: .storageModeShared) {
                overlayBuffers.append(buf)
            }
        }

        super.init()
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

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

        guard let descriptor = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            inFlightSemaphore.signal()
            return
        }

        let semaphore = inFlightSemaphore
        commandBuffer.addCompletedHandler { _ in
            semaphore.signal()
        }

        let drawableSize = SIMD2<Float>(Float(view.drawableSize.width), Float(view.drawableSize.height))
        let frame = arManager.currentFrame()
        let handOut = handTracker.currentOutput()

        if let frame {
            passthrough.encode(
                encoder: encoder,
                pixelBuffer: frame.pixelBuffer,
                imageSize: frame.imageResolution,
                viewportSize: drawableSize
            )
            encodeHands(
                encoder: encoder,
                hands: handOut.hands2D,
                imageSize: frame.imageResolution,
                viewportSize: drawableSize
            )
        }

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()

        if metricsAccumulator >= 0.1 {
            metricsAccumulator = 0
            let pose = arManager.currentHeadPose()
            let motion = arManager.currentMotionTelemetry()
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
                bodyState: "standing",
                headHeightM: pose.position.y,
                handDepthM: depth
            )
            DispatchQueue.main.async { [weak self] in
                self?.onMetricsUpdate?(snap)
            }
        }
    }

    private func encodeHands(
        encoder: MTLRenderCommandEncoder,
        hands: [HandSkeleton2D],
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

        // Match passthrough aspect-fill crop so joints align with the camera image.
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

        let handOut = handTracker.currentOutput()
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
