import Foundation

/// Spoken-reply seam. Callers and tests depend on this, so they never need the audio frameworks.
@MainActor
protocol VoiceReplyOutput {
    /// True when the current output is private (earbuds, headphones, car, wireless speaker), not the phone speaker.
    var isRoutePrivate: Bool { get }
    /// Returns true if it spoke, false if it stayed silent and the caller should show text and a haptic instead.
    func speak(_ text: String, allowPhoneSpeaker: Bool) -> Bool
}
