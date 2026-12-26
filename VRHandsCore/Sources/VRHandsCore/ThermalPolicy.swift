import Foundation

public enum AppThermalLevel: String, Sendable, Equatable {
    case nominal
    case fair
    case serious
    case critical
}

public struct ThermalAdaptation: Sendable, Equatable {
    public var handTrackingHz: Double
    public var browserSnapshotFPS: Double
    public var resolutionScaleCap: Float

    public init(handTrackingHz: Double, browserSnapshotFPS: Double, resolutionScaleCap: Float) {
        self.handTrackingHz = handTrackingHz
        self.browserSnapshotFPS = browserSnapshotFPS
        self.resolutionScaleCap = resolutionScaleCap
    }
}

public enum ThermalPolicy {
    /// Adapts workload to keep iPhone 12 mini (A14, 4 GB RAM) stable during 20+ minute sessions.
    public static func adaptation(for level: AppThermalLevel) -> ThermalAdaptation {
        switch level {
        case .nominal:
            return ThermalAdaptation(handTrackingHz: 30.0, browserSnapshotFPS: 12.0, resolutionScaleCap: 1.0)
        case .fair:
            return ThermalAdaptation(handTrackingHz: 30.0, browserSnapshotFPS: 10.0, resolutionScaleCap: 0.9)
        case .serious:
            return ThermalAdaptation(handTrackingHz: 15.0, browserSnapshotFPS: 5.0, resolutionScaleCap: 0.75)
        case .critical:
            return ThermalAdaptation(handTrackingHz: 10.0, browserSnapshotFPS: 3.0, resolutionScaleCap: 0.6)
        }
    }
}
