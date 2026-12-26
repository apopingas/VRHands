import MetalKit
import SwiftUI
import VRHandsCore

public struct MetalView: UIViewRepresentable {
    public let arManager: ARSessionManager
    public let handTracker: HandTracker
    public let stereoSettings: StereoCameraSettingsStore
    public let windowManager: WindowManager
    public let onRendererReady: ((Renderer) -> Void)?
    public let onMetricsUpdate: (DebugSnapshot) -> Void

    public init(
        arManager: ARSessionManager,
        handTracker: HandTracker,
        stereoSettings: StereoCameraSettingsStore,
        windowManager: WindowManager,
        onRendererReady: ((Renderer) -> Void)? = nil,
        onMetricsUpdate: @escaping (DebugSnapshot) -> Void
    ) {
        self.arManager = arManager
        self.handTracker = handTracker
        self.stereoSettings = stereoSettings
        self.windowManager = windowManager
        self.onRendererReady = onRendererReady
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
            handTracker: handTracker,
            stereoSettings: stereoSettings,
            windowManager: windowManager
        ) {
            renderer.onMetricsUpdate = onMetricsUpdate
            mtkView.delegate = renderer
            context.coordinator.renderer = renderer
            onRendererReady?(renderer)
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
