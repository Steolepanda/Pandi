import Foundation

enum LearningSource: String, Codable, CaseIterable, Sendable {
    case cursor
    case targetSelection
    case clipboard
    case manual
}

struct LearningRequest: Sendable {
    let text: String
    let knowledge: ModuleKnowledge
    let applicationContext: ApplicationContext?
    let source: LearningSource
}

struct GlossaryMatch: Identifiable, Equatable, Sendable {
    let entry: GlossaryEntry
    /// The exact span of the request text that matched the term or alias.
    let matchedText: String
    /// Module that supplied the entry (the active module or one of its bases).
    let moduleID: ModuleID

    var id: String { "\(moduleID.rawValue):\(entry.id)" }
}

struct CharacterReading: Equatable, Sendable {
    let character: String
    /// The reading in the captured word (行 is "háng" in 银行).
    let pinyin: String
    /// The word that gives the character a different reading than it has on
    /// its own; nil when the two readings agree.
    var word: String? = nil
    /// The character's reading on its own, when it differs from `pinyin`.
    var isolatedPinyin: String? = nil

    /// What to pronounce: the word when the reading depends on it, because a
    /// voice reads a lone polyphonic character with its default reading.
    var spokenText: String { word ?? character }
}

/// Translation is planned by the engine and executed by the presentation
/// layer, because Apple's on-device Translation framework (macOS 15+) hands
/// out sessions through SwiftUI.
struct TranslationPlan: Equatable, Sendable {
    let text: String
    let sourceLanguage: String?
    let targetLanguage: String
}

/// Identifies one attempt to translate a learning result. A retry keeps the
/// request ID and advances the attempt, while a new result starts at attempt 0.
struct LearningTranslationOperation: Equatable, Sendable {
    let requestID: UUID
    let attempt: Int
}

/// Tracks which async translation callback and watchdog still belong to the
/// visible request. Late work from an older result or retry is ignored.
struct LearningTranslationLifecycle: Equatable, Sendable {
    private(set) var requestID: UUID
    private(set) var attempt = 0
    private(set) var watchdogOperation: LearningTranslationOperation?

    init(requestID: UUID) {
        self.requestID = requestID
    }

    var currentOperation: LearningTranslationOperation {
        LearningTranslationOperation(requestID: requestID, attempt: attempt)
    }

    mutating func begin(requestID: UUID) {
        self.requestID = requestID
        attempt = 0
        watchdogOperation = nil
    }

    mutating func retry() {
        attempt += 1
        watchdogOperation = nil
    }

    func isCurrent(_ operation: LearningTranslationOperation) -> Bool {
        currentOperation == operation
    }

    @discardableResult
    mutating func startWatchdog(for operation: LearningTranslationOperation) -> Bool {
        guard isCurrent(operation) else { return false }
        watchdogOperation = operation
        return true
    }

    @discardableResult
    mutating func finishWatchdog(for operation: LearningTranslationOperation) -> Bool {
        guard isCurrent(operation), watchdogOperation == operation else { return false }
        watchdogOperation = nil
        return true
    }
}

struct LearningResponse: Sendable {
    let originalText: String
    let moduleID: ModuleID
    let detectedLanguage: String?
    let pinyin: String?
    let characterBreakdown: [CharacterReading]
    let glossaryMatches: [GlossaryMatch]
    let translationPlan: TranslationPlan?
}

protocol LearningEngine: Sendable {
    func process(_ request: LearningRequest) async throws -> LearningResponse
}
