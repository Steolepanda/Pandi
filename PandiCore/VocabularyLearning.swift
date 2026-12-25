import Foundation

public enum LearningMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case assist
    case challenge
    case adaptive

    public var id: String { rawValue }
}

public struct VocabularyKnowledgeState: Codable, Equatable, Sendable {
    public let vocabularyID: String
    public var encounterCount: Int
    public var helpRequestCount: Int
    public var successfulRecallCount: Int
    public var lastEncountered: Date?
    public var lastReviewed: Date?
    public var nextReview: Date?
    public var masteryLevel: Int

    public init(
        vocabularyID: String,
        encounterCount: Int = 0,
        helpRequestCount: Int = 0,
        successfulRecallCount: Int = 0,
        lastEncountered: Date? = nil,
        lastReviewed: Date? = nil,
        nextReview: Date? = nil,
        masteryLevel: Int = 0
    ) {
        self.vocabularyID = vocabularyID
        self.encounterCount = encounterCount
        self.helpRequestCount = helpRequestCount
        self.successfulRecallCount = successfulRecallCount
        self.lastEncountered = lastEncountered
        self.lastReviewed = lastReviewed
        self.nextReview = nextReview
        self.masteryLevel = masteryLevel
    }
}

public enum VocabularyEventKind: String, Codable, CaseIterable, Sendable {
    case suggestionShown
    case suggestionAccepted
    case saved
    case revealed
    case recalledCorrectly
    case recalledIncorrectly
    case dismissed
}

/// Event records contain vocabulary identifiers only. They never contain a
/// host sentence or surrounding text.
public struct VocabularyLearningEvent: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let vocabularyID: String
    public let kind: VocabularyEventKind
    public let timestamp: Date

    public init(id: UUID = UUID(), vocabularyID: String, kind: VocabularyEventKind, timestamp: Date) {
        self.id = id
        self.vocabularyID = vocabularyID
        self.kind = kind
        self.timestamp = timestamp
    }
}

public struct SavedVocabulary: Codable, Equatable, Identifiable, Sendable {
    public let vocabularyID: String
    public let originalText: String
    public let chinese: String
    public let pinyin: String
    public let meaning: String
    public let alternatives: [String]
    public let moduleID: String
    public let savedAt: Date

    public var id: String { vocabularyID }

    public init(
        vocabularyID: String,
        originalText: String,
        chinese: String,
        pinyin: String,
        meaning: String,
        alternatives: [String],
        moduleID: String,
        savedAt: Date
    ) {
        self.vocabularyID = vocabularyID
        self.originalText = originalText
        self.chinese = chinese
        self.pinyin = pinyin
        self.meaning = meaning
        self.alternatives = alternatives
        self.moduleID = moduleID
        self.savedAt = savedAt
    }
}

/// Small, deterministic review ledger. Its intervals are simple scheduling
/// hints, not a validated spaced-repetition algorithm.
public struct VocabularyLedger: Codable, Equatable, Sendable {
    public private(set) var states: [String: VocabularyKnowledgeState]
    public private(set) var savedVocabulary: [String: SavedVocabulary]
    public private(set) var events: [VocabularyLearningEvent]

    public init(
        states: [String: VocabularyKnowledgeState] = [:],
        savedVocabulary: [String: SavedVocabulary] = [:],
        events: [VocabularyLearningEvent] = []
    ) {
        self.states = states
        self.savedVocabulary = savedVocabulary
        self.events = events
    }

    public func state(for vocabularyID: String) -> VocabularyKnowledgeState? {
        states[vocabularyID]
    }

    public var reviewQueue: [SavedVocabulary] {
        savedVocabulary.values.sorted { lhs, rhs in
            let leftDue = states[lhs.vocabularyID]?.nextReview ?? .distantPast
            let rightDue = states[rhs.vocabularyID]?.nextReview ?? .distantPast
            if leftDue != rightDue { return leftDue < rightDue }
            return lhs.originalText.localizedCaseInsensitiveCompare(rhs.originalText) == .orderedAscending
        }
    }

    public func shouldUseChallenge(for vocabularyID: String, mode: LearningMode) -> Bool {
        switch mode {
        case .assist: return false
        case .challenge: return (states[vocabularyID]?.encounterCount ?? 0) > 1
        case .adaptive:
            guard let state = states[vocabularyID] else { return false }
            if state.helpRequestCount > state.successfulRecallCount { return false }
            return state.masteryLevel >= 2 || state.successfulRecallCount >= 2
        }
    }

    public mutating func record(
        _ kind: VocabularyEventKind,
        suggestion: VocabularySuggestion,
        moduleID: String,
        at timestamp: Date = Date()
    ) {
        events.append(VocabularyLearningEvent(vocabularyID: suggestion.vocabularyID, kind: kind, timestamp: timestamp))
        if events.count > 300 { events.removeFirst(events.count - 300) }

        var state = states[suggestion.vocabularyID] ?? VocabularyKnowledgeState(vocabularyID: suggestion.vocabularyID)
        switch kind {
        case .suggestionShown:
            state.encounterCount += 1
            state.lastEncountered = timestamp
        case .suggestionAccepted, .dismissed:
            break
        case .saved:
            savedVocabulary[suggestion.vocabularyID] = SavedVocabulary(
                vocabularyID: suggestion.vocabularyID,
                originalText: suggestion.originalText,
                chinese: suggestion.replacement,
                pinyin: suggestion.pinyin,
                meaning: suggestion.meaning,
                alternatives: suggestion.alternatives,
                moduleID: moduleID,
                savedAt: timestamp
            )
        case .revealed:
            state.helpRequestCount += 1
        case .recalledCorrectly:
            state.successfulRecallCount += 1
            state.masteryLevel = min(5, state.masteryLevel + 1)
            state.lastReviewed = timestamp
            let intervals: [TimeInterval] = [86_400, 3 * 86_400, 7 * 86_400, 14 * 86_400, 30 * 86_400]
            state.nextReview = timestamp.addingTimeInterval(intervals[max(0, state.masteryLevel - 1)])
        case .recalledIncorrectly:
            state.helpRequestCount += 1
            state.masteryLevel = max(0, state.masteryLevel - 1)
            state.lastReviewed = timestamp
            state.nextReview = timestamp
        }
        states[suggestion.vocabularyID] = state
    }

    public mutating func removeSavedVocabulary(id: String) {
        savedVocabulary.removeValue(forKey: id)
    }

    public func merging(_ other: VocabularyLedger) -> VocabularyLedger {
        var combinedStates = states
        for (id, incoming) in other.states {
            guard var current = combinedStates[id] else {
                combinedStates[id] = incoming
                continue
            }
            current.encounterCount = max(current.encounterCount, incoming.encounterCount)
            current.helpRequestCount = max(current.helpRequestCount, incoming.helpRequestCount)
            current.successfulRecallCount = max(current.successfulRecallCount, incoming.successfulRecallCount)
            current.masteryLevel = max(current.masteryLevel, incoming.masteryLevel)
            current.lastEncountered = [current.lastEncountered, incoming.lastEncountered].compactMap { $0 }.max()
            current.lastReviewed = [current.lastReviewed, incoming.lastReviewed].compactMap { $0 }.max()
            current.nextReview = [current.nextReview, incoming.nextReview].compactMap { $0 }.min()
            combinedStates[id] = current
        }

        var combinedSaved = savedVocabulary
        for (id, item) in other.savedVocabulary {
            if let existing = combinedSaved[id], existing.savedAt > item.savedAt { continue }
            combinedSaved[id] = item
        }
        let eventMap = Dictionary((events + other.events).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let combinedEvents = eventMap.values.sorted { $0.timestamp < $1.timestamp }.suffix(300)
        return VocabularyLedger(states: combinedStates, savedVocabulary: combinedSaved, events: Array(combinedEvents))
    }
}
