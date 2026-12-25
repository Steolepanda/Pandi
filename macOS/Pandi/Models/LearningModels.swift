import Foundation

public enum LearningSource: String, Codable, CaseIterable, Sendable {
    case cursor
    case targetSelection
    case nativeSelection
    case clipboard
    case manual
}

public enum LearningIntent: Equatable, Sendable {
    case ordinary
    case contextualWord
}

public enum LearningContextProvenance: String, Sendable {
    case accessibility
    case neighboringOCR
    case selectedRegion
}

/// A bounded sentence window and the exact selected span within it. AX text
/// ranges are UTF-16 based, so the stored range uses the same coordinate space.
public struct LearningTextContext: Equatable, Sendable {
    public let text: String
    public let focusRange: NSRange
    public let provenance: LearningContextProvenance
    public let isTruncated: Bool

    public init?(text: String, focusRange: NSRange, provenance: LearningContextProvenance, isTruncated: Bool) {
        let value = text as NSString
        guard focusRange.location >= 0, focusRange.length > 0,
              focusRange.location <= value.length,
              focusRange.length <= value.length - focusRange.location,
              Range(focusRange, in: text) != nil,
              value.rangeOfComposedCharacterSequences(for: focusRange) == focusRange else { return nil }
        self.text = text
        self.focusRange = focusRange
        self.provenance = provenance
        self.isTruncated = isTruncated
    }

    public var focusText: String {
        (text as NSString).substring(with: focusRange)
    }

    public var before: String {
        (text as NSString).substring(to: focusRange.location)
    }

    public var after: String {
        (text as NSString).substring(from: NSMaxRange(focusRange))
    }

    public func replacingFocus(with replacement: String) -> String {
        (text as NSString).replacingCharacters(in: focusRange, with: replacement)
    }
}

public struct ContextualWordGlossaryCandidate: Codable, Equatable, Sendable {
    public let term: String
    public let language: String
    public let translations: [LocalizedText]
    public let definition: String?

    public init(term: String, language: String, translations: [LocalizedText], definition: String?) {
        self.term = term
        self.language = language
        self.translations = translations
        self.definition = definition
    }
}

public struct ContextualWordPlan: Equatable, Sendable {
    public let context: LearningTextContext
    public let targetLanguage: String
    public let glossaryCandidates: [ContextualWordGlossaryCandidate]
    public let moduleContext: String

    public init(context: LearningTextContext, targetLanguage: String, glossaryCandidates: [ContextualWordGlossaryCandidate], moduleContext: String) {
        self.context = context
        self.targetLanguage = targetLanguage
        self.glossaryCandidates = glossaryCandidates
        self.moduleContext = moduleContext
    }
}

public struct ContextualWordSuggestion: Equatable, Sendable {
    public let replacement: String
    public let meaningInEnglish: String
    public let alternatives: [String]
    public let needsMoreContext: Bool
    public let preserveOriginal: Bool

    public init(replacement: String, meaningInEnglish: String, alternatives: [String], needsMoreContext: Bool, preserveOriginal: Bool) {
        self.replacement = replacement
        self.meaningInEnglish = meaningInEnglish
        self.alternatives = alternatives
        self.needsMoreContext = needsMoreContext
        self.preserveOriginal = preserveOriginal
    }
}

public struct LearningRequest: Sendable {
    public let text: String
    public let knowledge: ModuleKnowledge
    public let source: LearningSource
    public let context: LearningTextContext?
    public let intent: LearningIntent
    public let contextualNotice: String?

    public init(
        text: String,
        knowledge: ModuleKnowledge,
        source: LearningSource,
        context: LearningTextContext? = nil,
        intent: LearningIntent = .ordinary,
        contextualNotice: String? = nil
    ) {
        self.text = text
        self.knowledge = knowledge
        self.source = source
        self.context = context
        self.intent = intent
        self.contextualNotice = contextualNotice
    }
}

public struct GlossaryMatch: Identifiable, Equatable, Sendable {
    public let entry: GlossaryEntry
    /// The exact span of the request text that matched the term or alias.
    public let matchedText: String
    /// Module that supplied the entry (the active module or one of its bases).
    public let moduleID: ModuleID

    public var id: String { "\(moduleID.rawValue):\(entry.id)" }

    public init(entry: GlossaryEntry, matchedText: String, moduleID: ModuleID) {
        self.entry = entry
        self.matchedText = matchedText
        self.moduleID = moduleID
    }
}

public struct CharacterReading: Equatable, Sendable {
    public let character: String
    /// The reading in the captured word (行 is "háng" in 银行).
    public let pinyin: String
    /// The word that gives the character a different reading than it has on
    /// its own; nil when the two readings agree.
    public var word: String? = nil
    /// The character's reading on its own, when it differs from `pinyin`.
    public var isolatedPinyin: String? = nil

    /// What to pronounce: the word when the reading depends on it, because a
    /// voice reads a lone polyphonic character with its default reading.
    public var spokenText: String { word ?? character }

    public init(character: String, pinyin: String, word: String? = nil, isolatedPinyin: String? = nil) {
        self.character = character
        self.pinyin = pinyin
        self.word = word
        self.isolatedPinyin = isolatedPinyin
    }
}

/// Translation is planned by the engine and executed by the presentation
/// layer, because Apple's on-device Translation framework (macOS 15+) hands
/// out sessions through SwiftUI.
public struct TranslationPlan: Equatable, Sendable {
    public let text: String
    public let sourceLanguage: String?
    public let targetLanguage: String

    public init(text: String, sourceLanguage: String?, targetLanguage: String) {
        self.text = text
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
    }
}

/// Identifies one attempt to translate a learning result. A retry keeps the
/// request ID and advances the attempt, while a new result starts at attempt 0.
public struct LearningTranslationOperation: Equatable, Sendable {
    public let requestID: UUID
    public let attempt: Int

    public init(requestID: UUID, attempt: Int) {
        self.requestID = requestID
        self.attempt = attempt
    }
}

/// Tracks which async translation callback and watchdog still belong to the
/// visible request. Late work from an older result or retry is ignored.
public struct LearningTranslationLifecycle: Equatable, Sendable {
    public private(set) var requestID: UUID
    public private(set) var attempt = 0
    public private(set) var watchdogOperation: LearningTranslationOperation?

    public init(requestID: UUID) {
        self.requestID = requestID
    }

    public var currentOperation: LearningTranslationOperation {
        LearningTranslationOperation(requestID: requestID, attempt: attempt)
    }

    public mutating func begin(requestID: UUID) {
        self.requestID = requestID
        attempt = 0
        watchdogOperation = nil
    }

    public mutating func retry() {
        attempt += 1
        watchdogOperation = nil
    }

    public func isCurrent(_ operation: LearningTranslationOperation) -> Bool {
        currentOperation == operation
    }

    @discardableResult
    public mutating func startWatchdog(for operation: LearningTranslationOperation) -> Bool {
        guard isCurrent(operation) else { return false }
        watchdogOperation = operation
        return true
    }

    @discardableResult
    public mutating func finishWatchdog(for operation: LearningTranslationOperation) -> Bool {
        guard isCurrent(operation), watchdogOperation == operation else { return false }
        watchdogOperation = nil
        return true
    }
}

public struct LearningResponse: Sendable {
    public let originalText: String
    public let moduleID: ModuleID
    public let detectedLanguage: String?
    public let pinyin: String?
    public let characterBreakdown: [CharacterReading]
    public let glossaryMatches: [GlossaryMatch]
    public let translationPlan: TranslationPlan?
    public let contextualWordPlan: ContextualWordPlan?
    public let contextualNotice: String?

    public init(
        originalText: String,
        moduleID: ModuleID,
        detectedLanguage: String?,
        pinyin: String?,
        characterBreakdown: [CharacterReading],
        glossaryMatches: [GlossaryMatch],
        translationPlan: TranslationPlan?,
        contextualWordPlan: ContextualWordPlan? = nil,
        contextualNotice: String? = nil
    ) {
        self.originalText = originalText
        self.moduleID = moduleID
        self.detectedLanguage = detectedLanguage
        self.pinyin = pinyin
        self.characterBreakdown = characterBreakdown
        self.glossaryMatches = glossaryMatches
        self.translationPlan = translationPlan
        self.contextualWordPlan = contextualWordPlan
        self.contextualNotice = contextualNotice
    }
}

public protocol LearningEngine: Sendable {
    func process(_ request: LearningRequest) async throws -> LearningResponse
}
