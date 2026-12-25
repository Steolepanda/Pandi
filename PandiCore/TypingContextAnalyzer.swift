import Foundation

public enum SuggestionSource: String, Codable, Sendable {
    case activeModule
    case baseModule
    case generalDictionary
    case normalizedDictionary
}

/// A UTF-16 range in `TypingContextSnapshot.fullContext`, matching UIKit's
/// text proxy and Foundation's NSRange conventions.
public struct UTF16TextRange: Codable, Equatable, Sendable {
    public let location: Int
    public let length: Int

    public init(location: Int, length: Int) {
        self.location = location
        self.length = length
    }
}

/// A bounded, transient snapshot of the text exposed by UITextDocumentProxy.
/// It is not persisted by PandiCore.
public struct TypingContextSnapshot: Equatable, Sendable {
    public let beforeInput: String
    public let afterInput: String
    public let selectedText: String?
    public let documentIdentifier: String?

    public init(beforeInput: String, afterInput: String, selectedText: String?, documentIdentifier: String?) {
        self.beforeInput = beforeInput
        self.afterInput = afterInput
        self.selectedText = selectedText
        self.documentIdentifier = documentIdentifier
    }

    public var fullContext: String {
        beforeInput + (selectedText ?? "") + afterInput
    }
}

public struct VocabularySuggestion: Equatable, Identifiable, Sendable {
    public let vocabularyID: String
    public let originalText: String
    public let replacement: String
    public let pinyin: String
    public let meaning: String
    public let contextBefore: String
    public let contextAfter: String
    public let exampleSentence: String
    public let alternatives: [String]
    public let confidence: Double
    public let source: SuggestionSource
    public let replacementRange: UTF16TextRange
    public let documentSnapshot: TypingContextSnapshot
    public let isSelectedText: Bool

    public var id: String { "\(vocabularyID):\(replacementRange.location):\(replacementRange.length)" }

    public init(
        vocabularyID: String,
        originalText: String,
        replacement: String,
        pinyin: String,
        meaning: String,
        contextBefore: String,
        contextAfter: String,
        exampleSentence: String,
        alternatives: [String],
        confidence: Double,
        source: SuggestionSource,
        replacementRange: UTF16TextRange,
        documentSnapshot: TypingContextSnapshot,
        isSelectedText: Bool
    ) {
        self.vocabularyID = vocabularyID
        self.originalText = originalText
        self.replacement = replacement
        self.pinyin = pinyin
        self.meaning = meaning
        self.contextBefore = contextBefore
        self.contextAfter = contextAfter
        self.exampleSentence = exampleSentence
        self.alternatives = alternatives
        self.confidence = confidence
        self.source = source
        self.replacementRange = replacementRange
        self.documentSnapshot = documentSnapshot
        self.isSelectedText = isSelectedText
    }
}

/// Deterministic offline code-switch detection. It only returns a suggestion
/// for a curated glossary entry and never edits the host document.
public struct TypingContextAnalyzer: Sendable {
    public static let maximumContextCharacters = 320
    public static let defaultMinimumConfidence = 0.55

    private struct Token {
        let text: String
        let range: NSRange
    }

    private struct Match {
        let entry: GlossaryEntry
        let scope: SuggestionSource
        let range: NSRange
        let normalized: Bool
        let wordCount: Int
    }

    private static let tokenExpression = try? NSRegularExpression(
        pattern: "[\\p{Latin}]+(?:['’\\-][\\p{Latin}]+)*"
    )
    private static let sentenceStops = Set(".!?。！？…;；\\n\\r")
    private static let pinyinOnlyTokens: Set<String> = [
        "a", "ai", "an", "ba", "bei", "bu", "chi", "de", "di", "dui", "er", "ge", "hao", "he", "hen", "jiu", "le", "ma", "mei", "ne", "ni", "nǐ", "wo", "xihuan", "ya", "yi", "you", "zai", "zenme", "zhongguo", "zhongwen"
    ]

    public init() {}

    public func analyze(
        _ snapshot: TypingContextSnapshot,
        knowledge: ModuleKnowledge,
        sourceLanguage: String = "en",
        minimumConfidence: Double = TypingContextAnalyzer.defaultMinimumConfidence
    ) -> VocabularySuggestion? {
        guard LanguageCode.base(sourceLanguage) == "en",
              LanguageCode.base(knowledge.targetLanguage) == "zh" else { return nil }
        let bounded = Self.boundedSnapshot(snapshot)
        let fullText = bounded.fullContext
        guard HanText.containsHan(fullText), !HanText.containsKanaOrHangul(fullText),
              let expression = Self.tokenExpression else { return nil }

        let value = fullText as NSString
        let cursor = (bounded.beforeInput as NSString).length
        let selectionLength = bounded.selectedText.map { ($0 as NSString).length } ?? 0
        let selectedRange = NSRange(location: cursor, length: selectionLength)
        let selected = bounded.selectedText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var matches: [Match] = []

        if !selected.isEmpty {
            if let candidate = match(selected, range: selectedRange, knowledge: knowledge, wordCount: Self.wordCount(selected)) {
                matches = [candidate]
            }
        } else {
            let searchRange = NSRange(location: 0, length: value.length)
            let tokens = expression.matches(in: fullText, range: searchRange).compactMap { result -> Token? in
                guard let range = Range(result.range, in: fullText) else { return nil }
                return Token(text: String(fullText[range]), range: result.range)
            }
            for start in tokens.indices {
                let upper = min(tokens.count, start + 5)
                guard start < upper else { continue }
                for end in start..<upper {
                    let span = NSRange(location: tokens[start].range.location, length: NSMaxRange(tokens[end].range) - tokens[start].range.location)
                    let phrase = value.substring(with: span)
                    guard Self.isPlausibleCodeSwitch(phrase, in: fullText, range: span),
                          let candidate = match(phrase, range: span, knowledge: knowledge, wordCount: end - start + 1) else { continue }
                    matches.append(candidate)
                }
            }
        }

        guard !matches.isEmpty else { return nil }
        let chosen = matches.sorted { lhs, rhs in
            let lhsDistance = Self.distance(lhs.range, from: cursor, selectionLength: selectionLength)
            let rhsDistance = Self.distance(rhs.range, from: cursor, selectionLength: selectionLength)
            if lhsDistance != rhsDistance { return lhsDistance < rhsDistance }
            if lhs.range.length != rhs.range.length { return lhs.range.length > rhs.range.length }
            return (knowledge.glossary.firstIndex(where: { $0.entry.id == lhs.entry.id }) ?? .max)
                < (knowledge.glossary.firstIndex(where: { $0.entry.id == rhs.entry.id }) ?? .max)
        }.first!

        let exactMatchConfidence = chosen.normalized ? 0.79 : (chosen.scope == .activeModule ? 0.97 : 0.93)
        let alternatives = Self.targetTranslations(of: chosen.entry, targetLanguage: knowledge.targetLanguage)
        let confidence = max(0, exactMatchConfidence - (alternatives.count > 1 ? 0.08 : 0))
        guard confidence >= minimumConfidence else { return nil }

        let replacement = Self.contextualChoice(
            entry: chosen.entry,
            translations: alternatives,
            context: fullText,
            range: chosen.range
        )
        let otherTranslations = alternatives.filter { $0 != replacement }
        let focusRange = chosen.range
        let (sentence, sentenceFocusRange) = Self.sentenceWindow(fullText, focusRange: focusRange)
        let sentenceValue = sentence as NSString
        let example = sentenceValue.replacingCharacters(in: sentenceFocusRange, with: replacement)
        let pinyin = PinyinTransliterator().spacedPinyin(for: replacement) ?? ""
        let scopedSource = chosen.normalized ? .normalizedDictionary : chosen.scope

        return VocabularySuggestion(
            vocabularyID: chosen.entry.id,
            originalText: value.substring(with: chosen.range),
            replacement: replacement,
            pinyin: pinyin,
            meaning: chosen.entry.id == "went-to"
                ? (chosen.entry.domainDefinition ?? chosen.entry.definition ?? chosen.entry.term)
                : (chosen.entry.definition ?? chosen.entry.domainDefinition ?? chosen.entry.term),
            contextBefore: sentenceValue.substring(to: sentenceFocusRange.location),
            contextAfter: sentenceValue.substring(from: NSMaxRange(sentenceFocusRange)),
            exampleSentence: example,
            alternatives: otherTranslations,
            confidence: confidence,
            source: scopedSource,
            replacementRange: UTF16TextRange(location: chosen.range.location, length: chosen.range.length),
            documentSnapshot: bounded,
            isSelectedText: selectionLength > 0
        )
    }

    public static func boundedSnapshot(_ snapshot: TypingContextSnapshot) -> TypingContextSnapshot {
        TypingContextSnapshot(
            beforeInput: String(snapshot.beforeInput.suffix(maximumContextCharacters * 2 / 3)),
            afterInput: String(snapshot.afterInput.prefix(maximumContextCharacters / 3)),
            selectedText: snapshot.selectedText.map { String($0.prefix(LearningContextExtractor.maximumFocusLength)) },
            documentIdentifier: snapshot.documentIdentifier
        )
    }

    private func match(_ phrase: String, range: NSRange, knowledge: ModuleKnowledge, wordCount: Int) -> Match? {
        guard !Self.looksLikePinyin(phrase) else { return nil }
        let normalizedPhrase = Self.fold(phrase)
        for scoped in knowledge.glossary {
            guard LanguageCode.base(scoped.entry.language) == "en" else { continue }
            let forms = [scoped.entry.term] + scoped.entry.aliases
            for form in forms where Self.fold(form) == normalizedPhrase {
                let scope: SuggestionSource = scoped.moduleID == knowledge.moduleID
                    ? (knowledge.moduleID.rawValue == "general" ? .generalDictionary : .activeModule)
                    : (scoped.moduleID.rawValue == "general" ? .generalDictionary : .baseModule)
                return Match(entry: scoped.entry, scope: scope, range: range, normalized: false, wordCount: wordCount)
            }
        }

        let normalized = Self.normalizedInflection(normalizedPhrase)
        guard normalized != normalizedPhrase else { return nil }
        for scoped in knowledge.glossary {
            guard LanguageCode.base(scoped.entry.language) == "en" else { continue }
            let forms = [scoped.entry.term] + scoped.entry.aliases
            for form in forms where Self.fold(form) == normalized {
                let scope: SuggestionSource = scoped.moduleID == knowledge.moduleID
                    ? (knowledge.moduleID.rawValue == "general" ? .generalDictionary : .activeModule)
                    : (scoped.moduleID.rawValue == "general" ? .generalDictionary : .baseModule)
                return Match(entry: scoped.entry, scope: scope, range: range, normalized: true, wordCount: wordCount)
            }
        }
        return nil
    }

    private static func targetTranslations(of entry: GlossaryEntry, targetLanguage: String) -> [String] {
        entry.translations
            .filter { LanguageCode.base($0.language) == LanguageCode.base(targetLanguage) }
            .map(\.text)
            .reduce(into: [String]()) { result, value in if !result.contains(value) { result.append(value) } }
    }

    private static func contextualChoice(entry: GlossaryEntry, translations: [String], context: String, range: NSRange) -> String {
        guard entry.id == "chinese-language", translations.count > 1 else { return translations.first ?? "" }
        let value = context as NSString
        let before = value.substring(to: range.location)
        if before.hasSuffix("学习") || before.hasSuffix("学") || before.hasSuffix("说") { return translations.first ?? "中文" }
        return translations.first ?? "中文"
    }

    private static func sentenceWindow(_ text: String, focusRange: NSRange) -> (String, NSRange) {
        let value = text as NSString
        var start = 0
        if focusRange.location > 0 {
            for index in stride(from: focusRange.location - 1, through: 0, by: -1) {
                if let scalar = UnicodeScalar(value.character(at: index)), sentenceStops.contains(Character(scalar)) {
                    start = index + 1
                    break
                }
            }
        }
        var end = value.length
        for index in NSMaxRange(focusRange)..<value.length {
            if let scalar = UnicodeScalar(value.character(at: index)), sentenceStops.contains(Character(scalar)) {
                end = index + 1
                break
            }
        }
        let sentence = value.substring(with: NSRange(location: start, length: end - start))
        return (sentence, NSRange(location: focusRange.location - start, length: focusRange.length))
    }

    private static func distance(_ range: NSRange, from cursor: Int, selectionLength: Int) -> Int {
        if selectionLength > 0 { return 0 }
        if NSMaxRange(range) <= cursor { return cursor - NSMaxRange(range) }
        return range.location - cursor
    }

    private static func isPlausibleCodeSwitch(_ phrase: String, in fullText: String, range: NSRange) -> Bool {
        guard !phrase.isEmpty else { return false }
        let nsText = fullText as NSString
        let before = range.location > 0 ? nsText.substring(with: NSRange(location: range.location - 1, length: 1)) : ""
        let after = NSMaxRange(range) < nsText.length ? nsText.substring(with: NSRange(location: NSMaxRange(range), length: 1)) : ""
        let unsafeBoundaries = CharacterSet(charactersIn: "@/_\\\\:")
        if before.unicodeScalars.contains(where: unsafeBoundaries.contains) || after.unicodeScalars.contains(where: unsafeBoundaries.contains) { return false }
        let neighborhood = nsText.substring(with: NSRange(location: max(0, range.location - 8), length: min(nsText.length - max(0, range.location - 8), range.length + 16))).lowercased()
        return !neighborhood.contains("://") && !neighborhood.contains("www.") && !neighborhood.contains("@")
    }

    private static func looksLikePinyin(_ phrase: String) -> Bool {
        let tokens = phrase.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        return !tokens.isEmpty && tokens.allSatisfy { pinyinOnlyTokens.contains($0) }
    }

    private static func normalizedInflection(_ phrase: String) -> String {
        let parts = phrase.split(separator: " ").map(String.init)
        guard let last = parts.last else { return phrase }
        var base: String?
        if last.hasSuffix("ies"), last.count > 4 {
            base = String(last.dropLast(3)) + "y"
        } else if last.hasSuffix("es"), last.count > 4 {
            base = String(last.dropLast(2))
        } else if last.hasSuffix("s"), last.count > 3 {
            base = String(last.dropLast())
        } else if last.hasSuffix("ied"), last.count > 4 {
            base = String(last.dropLast(3)) + "y"
        } else if last.hasSuffix("ed"), last.count > 4 {
            base = String(last.dropLast(2))
        } else if last.hasSuffix("ing"), last.count > 5 {
            let stem = String(last.dropLast(3))
            base = stem.hasSuffix("k") || stem.hasSuffix("t") ? stem : stem + "e"
        }
        guard let base else { return phrase }
        return (parts.dropLast() + [base]).joined(separator: " ")
    }

    private static func fold(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func wordCount(_ value: String) -> Int {
        value.split(whereSeparator: { $0.isWhitespace }).count
    }
}

/// Decides whether the next typed letter starts a sentence.
public enum SentenceCapitalization {
    public static func startsSentence(after text: String) -> Bool {
        var rest = Substring(text)
        var sawSpace = false
        while let last = rest.last, last.isWhitespace {
            if last.isNewline { return true }
            sawSpace = true
            rest.removeLast()
        }
        while let last = rest.last, "\"'”’)]）】」』".contains(last) { rest.removeLast() }
        guard let last = rest.last else { return true }
        // Chinese sentence marks need no following space; "3.5" and "e.g" do.
        return "。！？".contains(last) || (sawSpace && ".!?".contains(last))
    }
}
