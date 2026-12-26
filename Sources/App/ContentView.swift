import SwiftUI
import UIKit
import VRHandsCore
import WebKit

/// Hosts the hidden WKWebView behind the MetalView so takeSnapshot works while covered by Metal.
public struct HiddenWebViewContainer: UIViewRepresentable {
    public let webView: WKWebView

    public init(webView: WKWebView) {
        self.webView = webView
    }

    public func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .clear
        container.isUserInteractionEnabled = false
        webView.frame = CGRect(x: 0, y: 0, width: 920, height: 600)
        container.addSubview(webView)
        return container
    }

    public func updateUIView(_ uiView: UIView, context: Context) {
        if webView.superview !== uiView {
            webView.removeFromSuperview()
            uiView.addSubview(webView)
        }
    }
}

@MainActor
public final class VRSessionController: ObservableObject, InputProvider {
    public let arManager = ARSessionManager()
    public let handTracker = HandTracker()
    public let stereoSettings = StereoCameraSettingsStore()
    public let windowManager = WindowManager()
    public let feedback = GestureFeedback()
    public weak var renderer: Renderer?

    private var bodyDetector = BodyMotionDetector()
    private var clockApp: ClockApp?
    private var settingsApp: SettingsApp?
    private var keyboardApp: VirtualKeyboard?
    @Published public var browserApp: BrowserApp?

    @Published public var metrics = DebugSnapshot.empty
    @Published public var showDebug = true
    @Published public var stereoEnabled = true
    @Published public var currentBodyState: BodyMotionState = .standing

    public var headPose: HeadPose { arManager.currentHeadPose() }
    public var hands2D: [HandSkeleton2D] { handTracker.currentOutput().hands2D }
    public var hands3D: [HandSkeleton3D] { handTracker.currentOutput().hands3D }
    public var motionTelemetry: MotionTelemetry { arManager.currentMotionTelemetry() }
    public var bodyMotionState: BodyMotionState { currentBodyState }
    public var visionLatencyMs: Double { handTracker.currentOutput().latencyMs }
    public var lastHandConfidence: Float { handTracker.currentOutput().averageConfidence }
    public var thermalStateDescription: String { metrics.thermalState }

    public init() {
        stereoEnabled = stereoSettings.get().stereoEnabled
        let tracker = handTracker
        arManager.onFrameCaptured = { frame in
            tracker.process(frame: frame, orientation: .up)
        }

        windowManager.onMenuAction = { [weak self] kind in
            Task { @MainActor in
                self?.openApp(kind)
            }
        }
        windowManager.onWindowClick = { [weak self] win, uv in
            Task { @MainActor in
                guard let self else { return }
                switch win.kind {
                case .browser: self.browserApp?.handleClick(uv: uv)
                case .settings: self.settingsApp?.handleClick(uv: uv)
                case .keyboard: self.keyboardApp?.handleClick(uv: uv)
                case .clock, .menu: break
                }
            }
        }
        windowManager.onWindowScroll = { [weak self] win, delta in
            Task { @MainActor in
                if win.kind == .browser {
                    self?.browserApp?.scroll(delta: delta)
                }
            }
        }

        handTracker.onGestureEvents = { [weak self] events in
            Task { @MainActor in
                guard let self, let device = self.renderer?.device else { return }
                let hasClick = events.contains {
                    if case .pinchEnded(_, let isShort) = $0 { return isShort }
                    return false
                }
                if hasClick {
                    self.feedback.playClick()
                }
                self.windowManager.handleGestureEvents(events, headPose: self.headPose, device: device)
            }
        }
    }

    public func bindRenderer(_ renderer: Renderer) {
        self.renderer = renderer
        renderer.onFrameTick = { [weak self] pose, motion, timestamp in
            guard let self else { return }
            let events = self.bodyDetector.update(
                headPosition: pose.position,
                telemetry: motion,
                timestamp: timestamp
            )
            let state = self.bodyDetector.state
            renderer.currentBodyState = state.rawValue

            // Apply adaptive thermal policy for 20+ minute stability.
            let thermalLevel = Self.mapThermalState(ProcessInfo.processInfo.thermalState)
            let adaptation = ThermalPolicy.adaptation(for: thermalLevel)
            self.handTracker.setTargetHz(adaptation.handTrackingHz)
            self.stereoSettings.update { settings in
                if settings.internalResolutionScale > adaptation.resolutionScaleCap {
                    settings.internalResolutionScale = adaptation.resolutionScaleCap
                }
            }

            if !events.isEmpty {
                DispatchQueue.main.async {
                    self.currentBodyState = state
                }
            }

            DispatchQueue.main.async {
                self.clockApp?.updateIfNeeded(bodyState: state.rawValue, thermalState: thermalLevel.rawValue)
                self.browserApp?.setTargetFPS(adaptation.browserSnapshotFPS)
                self.browserApp?.captureIfNeeded()
            }
        }
    }

    public func openApp(_ kind: WindowAppKind) {
        guard let device = renderer?.device else { return }
        let win = windowManager.openWindow(kind: kind, headPose: headPose)
        switch kind {
        case .clock:
            clockApp = ClockApp(window: win, device: device)
            clockApp?.updateIfNeeded(bodyState: currentBodyState.rawValue, thermalState: metrics.thermalState)
        case .settings:
            let app = SettingsApp(window: win, device: device, settingsStore: stereoSettings)
            app.onCalibrateStanding = { [weak self] in self?.startStandingCalibration() }
            app.onCalibrateHand40cm = { [weak self] in self?.handTracker.requestDepthCalibration40cm() }
            settingsApp = app
        case .browser:
            let app = BrowserApp(window: win, device: device)
            app.onRequestKeyboard = { [weak self] in
                Task { @MainActor in
                    self?.openApp(.keyboard)
                }
            }
            browserApp = app
        case .keyboard:
            let kb = VirtualKeyboard(window: win, device: device)
            kb.onAction = { [weak self] action in
                self?.browserApp?.performKeyboardAction(action)
            }
            keyboardApp = kb
        case .menu:
            windowManager.togglePalmMenu(headPose: headPose, device: device)
        }
    }

    public func toggleStereo() {
        stereoEnabled.toggle()
        stereoSettings.update { $0.stereoEnabled = stereoEnabled }
    }

    public func startStandingCalibration() {
        bodyDetector.startCalibration()
    }

    public func recalibrateSeated() {
        bodyDetector.recalibrateNow(currentHeightMeters: headPose.position.y)
    }

    public func start() {
        arManager.start()
        bodyDetector.startCalibration()
    }

    public func pause() {
        arManager.pause()
    }

    private static func mapThermalState(_ state: ProcessInfo.ThermalState) -> AppThermalLevel {
        switch state {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .nominal
        }
    }
}

public struct ContentView: View {
    @StateObject private var controller = VRSessionController()

    public init() {}

    public var body: some View {
        ZStack(alignment: .topLeading) {
            // WKWebView hidden behind MetalView for live snapshot capture.
            if let webView = controller.browserApp?.webView {
                HiddenWebViewContainer(webView: webView)
                    .frame(width: 920, height: 600)
                    .opacity(0.01)
                    .allowsHitTesting(false)
            }

            MetalView(
                arManager: controller.arManager,
                handTracker: controller.handTracker,
                stereoSettings: controller.stereoSettings,
                windowManager: controller.windowManager,
                onRendererReady: { renderer in
                    controller.bindRenderer(renderer)
                }
            ) { snapshot in
                controller.metrics = snapshot
            }
            .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Button(controller.showDebug ? "Ocultar HUD" : "Debug") {
                        controller.showDebug.toggle()
                    }
                    .font(.caption2.bold())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.65), in: Capsule())
                    .foregroundStyle(.white)

                    Button(controller.stereoEnabled ? "Mono" : "VR") {
                        controller.toggleStereo()
                    }
                    .font(.caption2.bold())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.purple.opacity(0.75), in: Capsule())
                    .foregroundStyle(.white)

                    Button("Menú") {
                        if let device = controller.renderer?.device {
                            controller.windowManager.togglePalmMenu(headPose: controller.headPose, device: device)
                        }
                    }
                    .font(.caption2.bold())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.orange.opacity(0.75), in: Capsule())
                    .foregroundStyle(.white)

                    Button("Web") { controller.openApp(.browser) }
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(.blue.opacity(0.75), in: Capsule())
                        .foregroundStyle(.white)

                    Button("Reloj") { controller.openApp(.clock) }
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(.green.opacity(0.75), in: Capsule())
                        .foregroundStyle(.white)

                    Button("Ajustes") { controller.openApp(.settings) }
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(.indigo.opacity(0.75), in: Capsule())
                        .foregroundStyle(.white)
                }

                if controller.showDebug {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: "FPS: %.0f  |  Vision: %.1f ms", controller.metrics.fps, controller.metrics.visionLatencyMs))
                        Text(String(format: "Manos: %d  |  Conf: %.2f  |  Térmico: %@", controller.metrics.handCount, controller.metrics.handConfidence, controller.metrics.thermalState))
                        Text(String(format: "Prof. mano: %.0f cm  |  Cuerpo: %@  |  Tracking: %@", controller.metrics.handDepthM * 100, controller.metrics.bodyState, controller.metrics.trackingStatus))
                        Text(String(format: "CoreMotion |a|: %.2f g  gyro: (%.2f, %.2f, %.2f)", controller.metrics.accelG, controller.metrics.gyroRadS.x, controller.metrics.gyroRadS.y, controller.metrics.gyroRadS.z))
                        Text(String(format: "Altitud rel: %.2f m  |  H cabeza: %.2f m", controller.metrics.relativeAltitudeM, controller.metrics.headHeightM))
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.green)
                    .padding(8)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(12)
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            controller.start()
        }
        .onDisappear {
            controller.pause()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}
