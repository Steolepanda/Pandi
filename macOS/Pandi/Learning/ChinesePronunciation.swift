import AVFoundation
import Combine

/// Uses installed Mandarin voices only; never falls back to a non-Mandarin
/// system voice or queues up characters after rapid clicks.
@MainActor
final class ChinesePronunciation: ObservableObject {
    @Published private(set) var message: String?
    private let synthesizer = AVSpeechSynthesizer()

    func speak(_ character: String) {
        stop()
        let voice = AVSpeechSynthesisVoice.speechVoices()
            .filter { Self.languagePriority($0.language) != nil }
            .sorted {
                let lhs = Self.languagePriority($0.language)!
                let rhs = Self.languagePriority($1.language)!
                if lhs != rhs { return lhs < rhs }
                if $0.quality != $1.quality { return $0.quality.rawValue > $1.quality.rawValue }
                return $0.identifier < $1.identifier
            }.first
        guard let voice else {
            message = "Add a Mandarin Chinese voice in System Settings → Accessibility → Spoken Content (Read & Speak on newer macOS)."
            return
        }
        let utterance = AVSpeechUtterance(string: character)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.8
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        message = nil
    }

    /// zh-HK is Cantonese, so it must not be used for the pinyin reading.
    static func languagePriority(_ language: String) -> Int? {
        switch language.replacingOccurrences(of: "_", with: "-").lowercased() {
        case "zh-cn", "zh-hans-cn": 0
        case "zh-sg", "zh-hans-sg": 1
        case "zh-tw", "zh-hant-tw": 2
        default: nil
        }
    }
}
