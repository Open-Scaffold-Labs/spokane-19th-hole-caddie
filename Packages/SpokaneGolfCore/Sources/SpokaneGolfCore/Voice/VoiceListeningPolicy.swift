import Foundation

/// When the microphone may be open. Phase 1 never listens in the background: "Hey Spokane" is opt in, runs only during
/// an active round while the app is on screen, and stops the moment the app leaves the foreground.
public enum VoiceListeningPolicy {
    /// Scene phases the app can be in, mirrored here so the rule is tested without SwiftUI.
    public enum Phase: Equatable, Sendable {
        case active, inactive, background
    }

    public static func isForeground(_ phase: Phase) -> Bool { phase == .active }

    /// The "Hey Spokane" listener runs only when the golfer turned it on, a round is active and the app is on screen.
    public static func shouldListenForWakePhrase(heySpokaneEnabled: Bool, roundActive: Bool, phase: Phase) -> Bool {
        heySpokaneEnabled && roundActive && isForeground(phase)
    }

    /// Hold to talk and every other microphone session stop whenever the app is not active.
    public static func mayHoldMicrophone(phase: Phase) -> Bool { isForeground(phase) }
}
