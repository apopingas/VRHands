import Foundation
import simd
import VRHandsCore

/// Persistent stereo & lens settings backed by UserDefaults.
public final class StereoCameraSettingsStore: @unchecked Sendable {
    private let key = "com.ejemplo.vrhands.stereoSettings"
    private let lock = NSLock()
    private var cached: StereoLensSettings

    public init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode(StereoLensSettings.self, from: data) {
            cached = decoded
        } else {
            cached = .default
        }
    }

    public func get() -> StereoLensSettings {
        lock.lock()
        let copy = cached
        lock.unlock()
        return copy
    }

    public func update(_ transform: (inout StereoLensSettings) -> Void) {
        lock.lock()
        transform(&cached)
        let encoded = try? JSONEncoder().encode(cached)
        lock.unlock()
        if let encoded {
            UserDefaults.standard.set(encoded, forKey: key)
        }
    }

    public func reset() {
        update { $0 = .default }
    }
}
