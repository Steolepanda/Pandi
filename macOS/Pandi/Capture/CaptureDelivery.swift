import AppKit
import AVFoundation
import NaturalLanguage
import PandiCore

/// Per-command overrides of the Capture Text options in Settings. A nil
/// field uses the setting.
struct CaptureTextOptions: Equatable, Sendable {
    var keepLineBreaks: Bool?
    var speak: Bool?

    static let standard = CaptureTextOptions()
}

enum CapturedTextFormatter {
    /// Joins recognized lines into one paragraph: Latin lines with a space,
    /// CJK lines directly, and a word hyphenated across lines back together.
    static func joiningLines(_ text: String) -> String {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard var result = lines.first else { return "" }
        for line in lines.dropFirst() {
            guard let last = result.unicodeScalars.last, let next = line.unicodeScalars.first else { continue }
            if last == "-",
               result.unicodeScalars.dropLast().last.map(CharacterSet.letters.contains) == true,
               CharacterSet.lowercaseLetters.contains(next) {
                result.removeLast()
                result += line
            } else if HanText.isCJK(last) || HanText.isCJK(next) || Self.isCJKPunctuation(last) {
                result += line
            } else {
                result += " " + line
            }
        }
        return result
    }

    private static func isCJKPunctuation(_ scalar: Unicode.Scalar) -> Bool {
        (0x3000...0x303F).contains(scalar.value) || (0xFF00...0xFFEF).contains(scalar.value)
    }
}

/// Text collected by consecutive captures while Additive Clipboard is on.
struct AdditiveClipboardHistory: Equatable {
    private(set) var entries: [String] = []

    var combined: String { entries.joined(separator: "\n") }

    /// Adds `text` and returns everything collected so far.
    mutating func append(_ text: String) -> String {
        entries.append(text)
        return combined
    }

    mutating func clear() {
        entries.removeAll()
    }
}

enum LinkDetector {
    /// The web link when `text` is nothing but one http(s) URL; a bare domain
    /// such as example.com counts. Links inside prose are never opened.
    static func webURL(in text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace),
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = detector.firstMatch(in: trimmed, options: [], range: range),
              match.range == range,
              let url = match.url,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        return url
    }
}

/// Reads captured text aloud in a voice for the text's language.
@MainActor
final class CapturedTextSpeaker {
    private let synthesizer = AVSpeechSynthesizer()

    var isSpeaking: Bool { synthesizer.isSpeaking }

    func speak(_ text: String, wordsPerMinute: Double) {
        stop()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice(for: text)
        utterance.rate = Self.utteranceRate(wordsPerMinute: wordsPerMinute)
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    /// AVSpeech's default rate (0.5) is roughly 180 words per minute.
    nonisolated static func utteranceRate(wordsPerMinute: Double) -> Float {
        let rate = Float(wordsPerMinute / 180) * AVSpeechUtteranceDefaultSpeechRate
        return min(max(rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
    }

    private static func voice(for text: String) -> AVSpeechSynthesisVoice? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage else { return AVSpeechSynthesisVoice(language: nil) }
        switch language {
        case .simplifiedChinese, .traditionalChinese:
            // Mandarin, never Cantonese (zh-HK), as on the learning card.
            return AVSpeechSynthesisVoice.speechVoices()
                .filter { ChinesePronunciation.languagePriority($0.language) != nil }
                .min { ChinesePronunciation.languagePriority($0.language)! < ChinesePronunciation.languagePriority($1.language)! }
                ?? AVSpeechSynthesisVoice(language: "zh-CN")
        default:
            return AVSpeechSynthesisVoice(language: language.rawValue) ?? AVSpeechSynthesisVoice(language: nil)
        }
    }
}

/// Watches for Command–V in other apps so Additive Clipboard can start a new
/// collection after the user pastes. Global key monitoring needs the
/// Accessibility access that Learn Under Cursor already uses.
@MainActor
final class PasteMonitor {
    private var monitor: Any?

    var isRunning: Bool { monitor != nil }

    func start(onPaste: @escaping @MainActor () -> Void) {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard modifiers.subtracting(.capsLock) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "v" else { return }
            // Let the paste read the clipboard before the collection resets.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated { onPaste() }
            }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

enum CaptureSound {
    static func playSuccess() {
        NSSound(named: "Pop")?.play()
    }
}
