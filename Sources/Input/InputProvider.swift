import Foundation
import simd
import VRHandsCore

public enum TrackingHealth: String, Sendable, Equatable {
    case normal
    case initializing
    case limitedExcessiveMotion
    case limitedInsufficientFeatures
    case limitedRelocalizing
    case interrupted
    case unavailable
    case notStarted

    public var isUsablePosition: Bool {
        self == .normal
    }

    public var userMessage: String? {
        switch self {
        case .normal: return nil
        case .initializing: return "Inicializando tracking..."
        case .limitedExcessiveMotion: return "Movimiento muy rápido"
        case .limitedInsufficientFeatures: return "Poca textura o luz"
        case .limitedRelocalizing: return "Relocalizando..."
        case .interrupted: return "Sesión AR interrumpida"
        case .unavailable: return "ARKit no disponible"
        case .notStarted: return "Iniciando cámara..."
        }
    }
}

public struct HeadPose: Sendable {
    public var transform: simd_float4x4
    public var projectionMatrix: simd_float4x4
    public var intrinsics: simd_float3x3
    public var imageResolution: SIMD2<Int>
    public var timestamp: TimeInterval
    public var trackingHealth: TrackingHealth

    public var position: SIMD3<Float> {
        SIMD3<Float>(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
    }

    public var forward: SIMD3<Float> {
        -simd_normalize(SIMD3<Float>(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z))
    }

    public var right: SIMD3<Float> {
        simd_normalize(SIMD3<Float>(transform.columns.0.x, transform.columns.0.y, transform.columns.0.z))
    }

    public var up: SIMD3<Float> {
        simd_normalize(SIMD3<Float>(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z))
    }

    public static let identity = HeadPose(
        transform: matrix_identity_float4x4,
        projectionMatrix: matrix_identity_float4x4,
        intrinsics: matrix_identity_float3x3,
        imageResolution: SIMD2<Int>(1280, 720),
        timestamp: 0,
        trackingHealth: .notStarted
    )
}

/// Protocol decoupled from ARKit/Vision so a future SteamVR network driver can replace it.
@MainActor
public protocol InputProvider: AnyObject {
    var headPose: HeadPose { get }
    var hands2D: [HandSkeleton2D] { get }
    var hands3D: [HandSkeleton3D] { get }
    var motionTelemetry: MotionTelemetry { get }
    var bodyMotionState: BodyMotionState { get }
    var visionLatencyMs: Double { get }
    var lastHandConfidence: Float { get }
    var thermalStateDescription: String { get }

    func start()
    func pause()
}

public struct DebugSnapshot: Sendable, Equatable {
    public var fps: Double
    public var visionLatencyMs: Double
    public var handCount: Int
    public var handConfidence: Float
    public var thermalState: String
    public var trackingStatus: String
    public var accelG: Float
    public var gyroRadS: SIMD3<Float>
    public var relativeAltitudeM: Float
    public var bodyState: String
    public var headHeightM: Float
    public var handDepthM: Float

    public static let empty = DebugSnapshot(
        fps: 0,
        visionLatencyMs: 0,
        handCount: 0,
        handConfidence: 0,
        thermalState: "nominal",
        trackingStatus: "Iniciando...",
        accelG: 1.0,
        gyroRadS: .zero,
        relativeAltitudeM: 0,
        bodyState: "standing",
        headHeightM: 0,
        handDepthM: 0
    )
}
