import Foundation
import NaturalLanguage

/// Fully on-device learning engine: language detection, pinyin, and module
/// glossary lookup. Translation is planned here and executed by the learning
/// card through Apple's on-device Translation framework.
struct LocalLearningEngine: LearningEngine {
    /// Longest text that is analysed; longer captures are truncated.
    static let maximumTextLength = 2_000

    let nativeLanguage: String
    private let detector = LanguageDetector()
    private let transliterator = PinyinTransliterator()
    private let matcher = GlossaryMatcher()

    init(nativeLanguage: String? = nil) {
        self.nativeLanguage = nativeLanguage ?? Self.preferredNativeLanguage()
    }

    func process(_ request: LearningRequest) async throws -> LearningResponse {
        analyse(request)
    }

    func analyse(_ request: LearningRequest) -> LearningResponse {
        let text = String(request.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maximumTextLength))
        let knowledge = request.knowledge
        let detected = detector.dominantLanguage(of: text, constrainedTo: knowledge.supportedSourceLanguages)
        return LearningResponse(
            originalText: text,
            moduleID: knowledge.moduleID,
            detectedLanguage: detected,
            pinyin: transliterator.pinyin(for: text),
            characterBreakdown: transliterator.breakdown(for: text),
            glossaryMatches: matcher.matches(in: text, glossary: knowledge.glossary),
            translationPlan: translationPlan(for: text, detected: detected, targetLanguage: knowledge.targetLanguage)
        )
    }

    /// Text in the module's target language is translated into the user's
    /// own language; anything else is translated into the target language.
    func translationPlan(for text: String, detected: String?, targetLanguage: String) -> TranslationPlan? {
        guard text.rangeOfCharacter(from: .letters) != nil else { return nil }
        let targetBase = LanguageCode.base(targetLanguage)
        if let detected, LanguageCode.base(detected) == targetBase {
            guard LanguageCode.base(nativeLanguage) != targetBase else { return nil }
            return TranslationPlan(text: text, sourceLanguage: detected, targetLanguage: nativeLanguage)
        }
        return TranslationPlan(text: text, sourceLanguage: detected, targetLanguage: targetLanguage)
    }

    private static func preferredNativeLanguage() -> String {
        Locale.preferredLanguages.first.map(LanguageCode.base) ?? "en"
    }
}

enum LanguageCode {
    /// "zh-Hans" → "zh", "en-US" → "en".
    static func base(_ identifier: String) -> String {
        identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { String($0).lowercased() } ?? identifier.lowercased()
    }
}

struct LanguageDetector: Sendable {
    func dominantLanguage(of text: String, constrainedTo supported: [String] = []) -> String? {
        guard text.rangeOfCharacter(from: .letters) != nil else { return nil }
        let recognizer = NLLanguageRecognizer()
        let constraints = supported.map(Self.recognizerLanguage)
        if !constraints.isEmpty {
            recognizer.languageConstraints = constraints
        }
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage else { return nil }
        let base = LanguageCode.base(language.rawValue)
        // Japanese keeps its own Han usage; never fold it into Chinese.
        guard HanText.containsHan(text), base != "ja" else { return language.rawValue }

        // Han script is decisive for Chinese, but the recognizer is not: for
        // characters shared by both scripts ("回放") it guesses Traditional,
        // which made the learning card ask macOS for the Traditional on-device
        // model while the module targets Simplified Chinese. Trust the
        // characters when they are decisive, and otherwise fall back to the
        // variant the module declares.
        let declared = supported.first { LanguageCode.base($0) == "zh" }
        if let decisive = HanVariant.detect(in: text),
           supported.isEmpty || supported.contains(decisive) || declared == "zh" {
            return decisive
        }
        if base != "zh" { return declared ?? HanVariant.simplified }
        return declared ?? language.rawValue
    }

    /// The recognizer only accepts script-qualified Chinese: constraining it to
    /// a bare "zh" makes it report no language at all.
    private static func recognizerLanguage(_ identifier: String) -> NLLanguage {
        identifier.lowercased() == "zh" ? .simplifiedChinese : NLLanguage(rawValue: identifier)
    }
}

struct PinyinTransliterator: Sendable {
    var maximumBreakdownCharacters = 16

    /// Mandarin reading with tone marks. Non-Han text is kept unchanged.
    func pinyin(for text: String) -> String? {
        guard HanText.containsHan(text) else { return nil }
        return transliterate(text)
    }

    /// Unique Han characters in reading order with their isolated reading.
    /// Polyphonic characters may differ from the contextual reading above.
    func breakdown(for text: String) -> [CharacterReading] {
        var seen = Set<Character>()
        var readings: [CharacterReading] = []
        for character in text where character.unicodeScalars.allSatisfy(HanText.isHan) && !seen.contains(character) {
            seen.insert(character)
            guard let reading = transliterate(String(character)) else { continue }
            readings.append(CharacterReading(character: String(character), pinyin: reading))
            if readings.count == maximumBreakdownCharacters { break }
        }
        return readings
    }

    private func transliterate(_ text: String) -> String? {
        let mutable = NSMutableString(string: text)
        guard CFStringTransform(mutable, nil, kCFStringTransformMandarinLatin, false) else { return nil }
        return (mutable as String).trimmingCharacters(in: .whitespaces)
    }
}

struct GlossaryMatcher: Sendable {
    var maximumMatches = 8

    private struct Candidate {
        let range: Range<String.Index>
        let scoped: ScopedGlossaryEntry
        let order: Int
    }

    /// Finds glossary terms, aliases, and translations in `text`.
    /// Latin forms must match whole words; Han forms match as substrings.
    /// Longer overlapping matches win ("Low Cut" over "Cut"), each entry is
    /// reported once, and earlier modules in the chain win ties.
    func matches(in text: String, glossary: [ScopedGlossaryEntry]) -> [GlossaryMatch] {
        guard !text.isEmpty else { return [] }
        var candidates: [Candidate] = []
        for (order, scoped) in glossary.enumerated() {
            let entry = scoped.entry
            let forms = [entry.term] + entry.aliases + entry.translations.map(\.text)
            for form in forms {
                let trimmed = form.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, let range = firstRange(of: trimmed, in: text) else { continue }
                candidates.append(Candidate(range: range, scoped: scoped, order: order))
            }
        }

        candidates.sort {
            let lhsLength = text.distance(from: $0.range.lowerBound, to: $0.range.upperBound)
            let rhsLength = text.distance(from: $1.range.lowerBound, to: $1.range.upperBound)
            return lhsLength != rhsLength ? lhsLength > rhsLength : $0.order < $1.order
        }

        var accepted: [Candidate] = []
        var acceptedEntries = Set<String>()
        for candidate in candidates {
            guard !acceptedEntries.contains(candidate.scoped.entry.id),
                  !accepted.contains(where: { $0.range.overlaps(candidate.range) }) else { continue }
            accepted.append(candidate)
            acceptedEntries.insert(candidate.scoped.entry.id)
        }

        return accepted
            .sorted { $0.range.lowerBound < $1.range.lowerBound }
            .prefix(maximumMatches)
            .map { GlossaryMatch(entry: $0.scoped.entry, matchedText: String(text[$0.range]), moduleID: $0.scoped.moduleID) }
    }

    private func firstRange(of form: String, in text: String) -> Range<String.Index>? {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        let requiresWordBoundary = !HanText.containsCJK(form)
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let range = text.range(of: form, options: options, range: searchStart..<text.endIndex) {
            if !requiresWordBoundary || isWordBounded(range, in: text) {
                return range
            }
            searchStart = text.index(after: range.lowerBound)
        }
        return nil
    }

    private func isWordBounded(_ range: Range<String.Index>, in text: String) -> Bool {
        let before = range.lowerBound > text.startIndex ? text[text.index(before: range.lowerBound)] : nil
        let after = range.upperBound < text.endIndex ? text[range.upperBound] : nil
        return !isWordCharacter(before) && !isWordCharacter(after)
    }

    private func isWordCharacter(_ character: Character?) -> Bool {
        guard let character else { return false }
        return (character.isLetter || character.isNumber) && !character.unicodeScalars.contains(where: HanText.isCJK)
    }
}
