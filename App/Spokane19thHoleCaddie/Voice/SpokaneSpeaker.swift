import Foundation
@preconcurrency import AVFAudio

/// Speaks short caddie replies, but only into private audio unless the golfer allows the phone speaker.
@MainActor
final class SpokaneSpeaker: VoiceReplyOutput {
    private let synthesizer = AVSpeechSynthesizer()
    private let delegate = SpeakerDelegate()

    init() {
        synthesizer.delegate = delegate
    }

    var isSpeaking: Bool { synthesizer.isSpeaking }

    var isRoutePrivate: Bool {
        let privatePorts: [AVAudioSession.Port] = [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .headphones, .usbAudio, .airPlay, .carAudio]
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        return outputs.contains { privatePorts.contains($0.portType) }
    }

    @discardableResult
    func speak(_ text: String, allowPhoneSpeaker: Bool) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.allowBluetooth, .allowBluetoothA2DP, .duckOthers])
            try session.setActive(true)
        } catch {
            return false
        }
        guard allowPhoneSpeaker || isRoutePrivate else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            return false
        }
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        synthesizer.speak(utterance)
        return true
    }

    func stop() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
    }
}

/// Releases the audio session when speech ends so other audio comes back up. Callbacks arrive off the main thread.
private final class SpeakerDelegate: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        release(synthesizer)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        release(synthesizer)
    }

    private func release(_ synthesizer: AVSpeechSynthesizer) {
        guard !synthesizer.isSpeaking else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
