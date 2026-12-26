import MetalKit
import SwiftUI
import VRHandsCore

public struct MetalView: UIViewRepresentable {
    public let arManager: ARSessionManager
    public let handTracker: HandTracker
    public let onMetricsUpdate: (DebugSnapshot) -> Void

    public init(
        arManager: ARSessionManager,
        handTracker: HandTracker,
        onMetricsUpdate: @escaping (DebugSnapshot) -> Void
    ) {
        self.arManager = arManager
        self.handTracker = handTracker
        self.onMetricsUpdate = onMetricsUpdate
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeUIView(context: Context) -> MTKView {
        let mtkView = MTKView()
        mtkView.isPaused = false
        mtkView.enableSetNeedsDisplay = false
        if let renderer = Renderer(
            metalView: mtkView,
            arManager: arManager,
            handTracker: handTracker
        ) {
            renderer.onMetricsUpdate = onMetricsUpdate
            mtkView.delegate = renderer
            context.coordinator.renderer = renderer
        }
        return mtkView
    }

    public func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.renderer?.onMetricsUpdate = onMetricsUpdate
    }

    public final class Coordinator {
        var renderer: Renderer?
    }
}
