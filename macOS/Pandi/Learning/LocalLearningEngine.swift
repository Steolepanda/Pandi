import Foundation
import NaturalLanguage

/// Fully on-device learning engine: language detection, pinyin, and module
/// glossary lookup. Translation is planned here and executed by the learning
/// card through Apple's on-device Translation framework.
public struct LocalLearningEngine: LearningEngine {
    /// Longest text that is analysed; longer captures are truncated.
    public static let maximumTextLength = 2_000

    public let nativeLanguage: String
    private let detector = LanguageDetector()
    private let transliterator = PinyinTransliterator()
    private let matcher = GlossaryMatcher()

    public init(nativeLanguage: String? = nil) {
        self.nativeLanguage = nativeLanguage ?? Self.preferredNativeLanguage()
    }

    public func process(_ request: LearningRequest) async throws -> LearningResponse {
        analyse(request)
    }

    public func analyse(_ request: LearningRequest) -> LearningResponse {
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
            translationPlan: translationPlan(for: text, detected: detected, targetLanguage: knowledge.targetLanguage),
            contextualWordPlan: ContextualWordPlanner.plan(for: request, matcher: matcher),
            contextualNotice: request.contextualNotice
        )
    }

    /// Text in the module's target language is translated into the user's
    /// own language; anything else is translated into the target language.
    public func translationPlan(for text: String, detected: String?, targetLanguage: String) -> TranslationPlan? {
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

public enum LanguageCode {
    /// "zh-Hans" → "zh", "en-US" → "en".
    public static func base(_ identifier: String) -> String {
        identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { String($0).lowercased() } ?? identifier.lowercased()
    }
}

public struct LanguageDetector: Sendable {
    public init() {}

    public func dominantLanguage(of text: String, constrainedTo supported: [String] = []) -> String? {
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

/// Deterministic Mandarin readings for captured text.
///
/// `CFStringTransform` reads every character on its own, which is wrong for
/// polyphonic characters in common words: 音乐 came out as "yīn lè" and 调制
/// (modulation) as "diào zhì". The system's Chinese word segmentation
/// (`CFStringTokenizer`) reads whole words instead ("yīnyuè", "tiáozhì"), so
/// it supplies the readings and the transform is only a per-character
/// fallback. Simplified and Traditional text use their own dictionaries.
public struct PinyinTransliterator: Sendable {
    public var maximumBreakdownCharacters = 16

    public init(maximumBreakdownCharacters: Int = 16) {
        self.maximumBreakdownCharacters = maximumBreakdownCharacters
    }

    /// Mandarin reading with tone marks, written word by word as in standard
    /// pinyin ("yīnyuè zhìzuò", "xī'ān"). Non-Han text is kept unchanged.
    public func pinyin(for text: String) -> String? {
        guard HanText.containsHan(text) else { return nil }
        var output = ""
        var previousWasWord = false
        for segment in segments(of: text) {
            switch segment {
            case let .word(word):
                if previousWasWord { output += " " }
                output += word.syllables.map(Self.joinedWord) ?? word.reading ?? word.text
                previousWasWord = true
            case let .gap(gap):
                output += gap.map { Self.latinPunctuation[$0] ?? String($0) }.joined()
                previousWasWord = false
            }
        }
        return Self.normalizedSpacing(output)
    }

    /// Pinyin formatted one syllable per Han character, for compact learning
    /// cards where learners need to distinguish each syllable at a glance.
    public func spacedPinyin(for text: String) -> String? {
        let readings = breakdown(for: text).map(\.pinyin)
        if !readings.isEmpty { return readings.joined(separator: " ") }
        return pinyin(for: text)
    }

    /// Unique Han characters in reading order. Each reading is the one the
    /// character has in its word (行 háng in 银行); when that differs from the
    /// character on its own, the word and the isolated reading are kept too.
    /// A repeated character keeps the reading of its first occurrence.
    public func breakdown(for text: String) -> [CharacterReading] {
        var seen = Set<Character>()
        var readings: [CharacterReading] = []
        for case let .word(word) in segments(of: text) where word.reading != nil {
            let characters = Array(word.text)
            for (index, character) in characters.enumerated()
            where character.unicodeScalars.allSatisfy(HanText.isHan) && !seen.contains(character) {
                let alone = transliterate(String(character))
                guard let reading = word.syllables?[index] ?? alone else { continue }
                seen.insert(character)
                var result = CharacterReading(character: String(character), pinyin: reading)
                if characters.count > 1, let alone, alone != reading {
                    result.word = word.text
                    result.isolatedPinyin = alone
                }
                readings.append(result)
                if readings.count == maximumBreakdownCharacters { return readings }
            }
        }
        return readings
    }

    private struct Word {
        let text: String
        /// Pinyin for a Han word; nil for other text.
        let reading: String?
        /// One syllable per character, when the word is all Han and its
        /// reading could be split; otherwise nil.
        let syllables: [String]?
    }

    private enum Segment {
        case word(Word)
        /// Spaces and punctuation between words.
        case gap(String)
    }

    private func segments(of text: String) -> [Segment] {
        let string = text as NSString
        let variant = HanVariant.detect(in: text) == HanVariant.traditional ? HanVariant.traditional : HanVariant.simplified
        guard let tokenizer = CFStringTokenizerCreate(
            nil, text as CFString, CFRange(location: 0, length: string.length),
            kCFStringTokenizerUnitWord, Locale(identifier: variant) as CFLocale
        ) else {
            return [.word(Word(text: text, reading: transliterate(text), syllables: nil))]
        }
        var segments: [Segment] = []
        var cursor = 0
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            guard range.location != kCFNotFound, range.location >= cursor, range.length > 0 else { continue }
            if range.location > cursor {
                segments.append(.gap(string.substring(with: NSRange(location: cursor, length: range.location - cursor))))
            }
            let token = string.substring(with: NSRange(location: range.location, length: range.length))
            if HanText.containsHan(token) {
                let transcription = CFStringTokenizerCopyCurrentTokenAttribute(
                    tokenizer, kCFStringTokenizerAttributeLatinTranscription
                ) as? String
                let reading = transcription.flatMap { $0.isEmpty ? nil : Self.normalizedTranscription($0) }
                    ?? transliterate(token)
                segments.append(.word(Word(text: token, reading: reading, syllables: reading.flatMap { syllables(of: token, reading: $0) })))
            } else {
                segments.append(.word(Word(text: token, reading: nil, syllables: nil)))
            }
            cursor = range.location + range.length
        }
        if cursor < string.length {
            segments.append(.gap(string.substring(from: cursor)))
        }
        return segments
    }

    private func syllables(of word: String, reading: String) -> [String]? {
        let characters = Array(word)
        guard characters.allSatisfy({ $0.unicodeScalars.allSatisfy(HanText.isHan) }) else { return nil }
        if characters.count == 1 { return [reading] }
        return Self.split(reading, guidedBy: characters.map { transliterate(String($0)) })
    }

    private func transliterate(_ text: String) -> String? {
        let mutable = NSMutableString(string: text)
        guard CFStringTransform(mutable, nil, kCFStringTransformMandarinLatin, false) else { return nil }
        return (mutable as String).trimmingCharacters(in: .whitespaces)
    }

    /// The tokenizer writes ü as "v" with the tone as a combining mark
    /// ("lv̀" for 滤). The "v" and its mark form one `Character`, so the
    /// replacement works on scalars before composing "lǜ".
    public static func normalizedTranscription(_ transcription: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in transcription.unicodeScalars {
            switch scalar {
            case "v": scalars.append("ü")
            case "V": scalars.append("Ü")
            default: scalars.append(scalar)
            }
        }
        return String(scalars).precomposedStringWithCanonicalMapping
    }

    /// Splits a word's reading ("yínháng") into one syllable per character,
    /// guided by each character's isolated reading (yín, xíng). Matching runs
    /// from both ends, ignoring tones, so exactly one polyphonic character
    /// can take the remainder ("háng"). Anything less certain returns nil and
    /// the caller falls back to isolated readings.
    public static func split(_ reading: String, guidedBy isolated: [String?]) -> [String]? {
        let separators: Set<Character> = [" ", "'", "’", "-"]
        let toned = Array(reading).filter { !separators.contains($0) }
        let folded = toned.map(fold)
        var expected: [[Character]] = []
        for syllable in isolated {
            guard let syllable else { return nil }
            let characters = Array(syllable).filter { !separators.contains($0) }.map(fold)
            guard !characters.isEmpty else { return nil }
            expected.append(characters)
        }

        var result = [String?](repeating: nil, count: expected.count)
        var left = 0
        var start = 0
        while left < expected.count, folded[start...].starts(with: expected[left]) {
            result[left] = String(toned[start..<(start + expected[left].count)])
            start += expected[left].count
            left += 1
        }
        var right = expected.count - 1
        var end = folded.count
        while right >= left, end - expected[right].count >= start,
              folded[(end - expected[right].count)..<end].elementsEqual(expected[right]) {
            result[right] = String(toned[(end - expected[right].count)..<end])
            end -= expected[right].count
            right -= 1
        }
        if left > right {
            guard start == end else { return nil }
        } else if left == right, start < end {
            result[left] = String(toned[start..<end])
        } else {
            return nil
        }
        return result.compactMap { $0 }
    }

    /// Joins a word's syllables, separating a syllable that starts with a, o,
    /// or e with an apostrophe as standard pinyin does ("xī'ān", "dì'èr").
    public static func joinedWord(_ syllables: [String]) -> String {
        syllables.enumerated().map { index, syllable in
            guard index > 0, let first = syllable.first, ["a", "o", "e"].contains(fold(first)) else { return syllable }
            return "'" + syllable
        }.joined()
    }

    private static func fold(_ character: Character) -> Character {
        let folded = String(character).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return folded.count == 1 ? Character(folded) : character
    }

    private static let latinPunctuation: [Character: String] = [
        "，": ", ", "、": ", ", "。": ". ", "；": "; ", "：": ": ", "！": "! ", "？": "? ",
        "（": " (", "）": ") ", "“": "\"", "”": "\"", "‘": "'", "’": "'", "《": "«", "》": "»",
        "【": "[", "】": "]", "\u{3000}": " ",
    ]

    /// Collapses repeated spaces, removes spaces before closing punctuation,
    /// and trims each line. Line breaks from multi-line captures are kept.
    private static func normalizedSpacing(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            var result = ""
            for character in line {
                if character == " ", result.last == " " { continue }
                if [",", ".", ";", ":", "!", "?", ")"].contains(character), result.last == " " { result.removeLast() }
                result.append(character)
            }
            return result.trimmingCharacters(in: .whitespaces)
        }.joined(separator: "\n")
    }
}

public struct GlossaryMatcher: Sendable {
    public var maximumMatches = 8

    public init(maximumMatches: Int = 8) {
        self.maximumMatches = maximumMatches
    }

    private struct Candidate {
        let range: Range<String.Index>
        let scoped: ScopedGlossaryEntry
        let order: Int
    }

    /// Finds glossary terms, aliases, and translations in `text`.
    /// Latin forms must match whole words; Han forms match as substrings.
    /// Longer overlapping matches win ("Low Cut" over "Cut"), each entry is
    /// reported once, and earlier modules in the chain win ties.
    public func matches(in text: String, glossary: [ScopedGlossaryEntry]) -> [GlossaryMatch] {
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
