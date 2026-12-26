import AVFAudio
import VRHandsCore

/// Plays subtle system/feedback click sounds on pinch gestures.
@MainActor
public final class GestureFeedback {
    public init() {}

    public func playClick() {
        AudioServicesPlaySystemSound(1104)
    }
}
