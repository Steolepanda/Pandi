import Foundation

// MARK: Settings

/// How often the notification drill shows a character and quizzes one.
public struct CharacterDrillSettings: Codable, Equatable, Sendable {
    public static let showIntervalChoices = [10, 15, 20, 30]
    public static let quizIntervalChoices = [30, 60, 120]
    public static let newCharactersPerDayChoices = [3, 5, 8, 12, 20]
    public static let skipMostCommonChoices = [0, 100, 250, 500, 1000]

    public var isEnabled: Bool
    /// Minutes between character notifications.
    public var showIntervalMinutes: Int
    public var quizzesEnabled: Bool
    /// Minutes between quiz notifications. A quiz takes the place of the
    /// character notification due at the same time.
    public var quizIntervalMinutes: Int
    /// Notifications are sent from `activeStartHour` until `activeEndHour`
    /// (local time). An end at or before the start wraps past midnight.
    public var activeStartHour: Int
    public var activeEndHour: Int
    public var newCharactersPerDay: Int
    /// Skips the most common characters of the deck for learners who
    /// already know them.
    public var skipMostCommon: Int

    public init(
        isEnabled: Bool = false,
        showIntervalMinutes: Int = 20,
        quizzesEnabled: Bool = true,
        quizIntervalMinutes: Int = 60,
        activeStartHour: Int = 9,
        activeEndHour: Int = 22,
        newCharactersPerDay: Int = 8,
        skipMostCommon: Int = 0
    ) {
        self.isEnabled = isEnabled
        self.showIntervalMinutes = showIntervalMinutes
        self.quizzesEnabled = quizzesEnabled
        self.quizIntervalMinutes = quizIntervalMinutes
        self.activeStartHour = activeStartHour
        self.activeEndHour = activeEndHour
        self.newCharactersPerDay = newCharactersPerDay
        self.skipMostCommon = skipMostCommon
    }

    public init(from decoder: Decoder) throws {
        // Missing keys fall back to defaults so stored settings survive new fields.
        let defaults = CharacterDrillSettings()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? defaults.isEnabled
        showIntervalMinutes = try container.decodeIfPresent(Int.self, forKey: .showIntervalMinutes) ?? defaults.showIntervalMinutes
        quizzesEnabled = try container.decodeIfPresent(Bool.self, forKey: .quizzesEnabled) ?? defaults.quizzesEnabled
        quizIntervalMinutes = try container.decodeIfPresent(Int.self, forKey: .quizIntervalMinutes) ?? defaults.quizIntervalMinutes
        activeStartHour = try container.decodeIfPresent(Int.self, forKey: .activeStartHour) ?? defaults.activeStartHour
        activeEndHour = try container.decodeIfPresent(Int.self, forKey: .activeEndHour) ?? defaults.activeEndHour
        newCharactersPerDay = try container.decodeIfPresent(Int.self, forKey: .newCharactersPerDay) ?? defaults.newCharactersPerDay
        skipMostCommon = try container.decodeIfPresent(Int.self, forKey: .skipMostCommon) ?? defaults.skipMostCommon
    }

    public static let `default` = CharacterDrillSettings()

    /// At least five minutes, so a day never needs more than the
    /// notification budget allows.
    public var effectiveShowInterval: Int { max(5, showIntervalMinutes) }

    /// The quiz interval rounded up to a multiple of the show interval, and at
    /// least twice it, so a character notification always falls between two
    /// quizzes.
    public var effectiveQuizInterval: Int {
        let show = effectiveShowInterval
        let quiz = max(quizIntervalMinutes, show * 2)
        return (quiz + show - 1) / show * show
    }

    /// Quiz choices that work with the current show interval.
    public var validQuizIntervalChoices: [Int] {
        Self.quizIntervalChoices.filter { $0 % effectiveShowInterval == 0 && $0 >= effectiveShowInterval * 2 }
    }

    var activeWindowMinutes: Int {
        let start = min(23, max(0, activeStartHour))
        let end = min(24, max(0, activeEndHour))
        let hours = end > start ? end - start : end + 24 - start
        return hours * 60
    }
}

// MARK: Progress

public struct CharacterProgress: Codable, Equatable, Sendable {
    /// Correct answers in a row after which a character leaves the rotation.
    public static let masteryStreak = 3

    public let character: String
    public var introducedAt: Date?
    public var lastShownAt: Date?
    public var timesShown: Int
    public var correctCount: Int
    public var incorrectCount: Int
    public var streak: Int
    public var lastQuizzedAt: Date?
    public var isKnown: Bool

    public init(
        character: String,
        introducedAt: Date? = nil,
        lastShownAt: Date? = nil,
        timesShown: Int = 0,
        correctCount: Int = 0,
        incorrectCount: Int = 0,
        streak: Int = 0,
        lastQuizzedAt: Date? = nil,
        isKnown: Bool = false
    ) {
        self.character = character
        self.introducedAt = introducedAt
        self.lastShownAt = lastShownAt
        self.timesShown = timesShown
        self.correctCount = correctCount
        self.incorrectCount = incorrectCount
        self.streak = streak
        self.lastQuizzedAt = lastQuizzedAt
        self.isKnown = isKnown
    }

    public var isMastered: Bool { streak >= Self.masteryStreak }
    /// Known or mastered characters are no longer shown or quizzed.
    public var isRetired: Bool { isKnown || isMastered }
    public var isLearning: Bool { introducedAt != nil && !isRetired }
}

public enum DrillItemKind: String, Codable, Sendable {
    case show
    case quiz
}

/// One pending notification. The gloss travels with it so an answer can be
/// checked even before the glossary has loaded.
public struct ScheduledDrillItem: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: DrillItemKind
    public let character: String
    public let gloss: String
    public let pinyin: String
    public let fireDate: Date

    public init(id: String = UUID().uuidString, kind: DrillItemKind, character: String, gloss: String, pinyin: String, fireDate: Date) {
        self.id = id
        self.kind = kind
        self.character = character
        self.gloss = gloss
        self.pinyin = pinyin
        self.fireDate = fireDate
    }
}

/// Something that happened to a character. Progress is folded from these,
/// so two devices merge by taking the union of their events: no count or
/// streak is lost when both were used between syncs.
public struct DrillEvent: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// A character notification was delivered.
        case shown
        /// A quiz was delivered (answered or not).
        case asked
        case correct
        case incorrect
        /// "I know this".
        case known
        /// Reset progress: everything before it is ignored, on every device.
        case reset
    }

    public let id: UUID
    public let kind: Kind
    /// Empty for `reset`.
    public let character: String
    public let date: Date

    public init(id: UUID = UUID(), kind: Kind, character: String, date: Date) {
        self.id = id
        self.kind = kind
        self.character = character
        self.date = date
    }

    /// Orders events the same way on every device.
    static func precedes(_ lhs: DrillEvent, _ rhs: DrillEvent) -> Bool {
        if lhs.date != rhs.date { return lhs.date < rhs.date }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    /// Progress per character from events in any order.
    public static func fold(_ events: [DrillEvent]) -> [String: CharacterProgress] {
        let ordered = events.sorted(by: precedes)
        let start = ordered.lastIndex(where: { $0.kind == .reset }).map { $0 + 1 } ?? 0
        var progress: [String: CharacterProgress] = [:]
        for event in ordered[start...] where !event.character.isEmpty {
            var entry = progress[event.character] ?? CharacterProgress(character: event.character)
            switch event.kind {
            case .shown:
                if entry.introducedAt == nil { entry.introducedAt = event.date }
                entry.timesShown += 1
                entry.lastShownAt = event.date
            case .asked:
                entry.lastQuizzedAt = event.date
            case .correct:
                if entry.introducedAt == nil { entry.introducedAt = event.date }
                entry.lastQuizzedAt = event.date
                entry.correctCount += 1
                entry.streak += 1
            case .incorrect:
                if entry.introducedAt == nil { entry.introducedAt = event.date }
                entry.lastQuizzedAt = event.date
                entry.incorrectCount += 1
                entry.streak = 0
            case .known:
                if entry.introducedAt == nil { entry.introducedAt = event.date }
                entry.isKnown = true
            case .reset:
                continue
            }
            progress[event.character] = entry
        }
        return progress
    }
}

public struct CharacterDrillState: Codable, Equatable, Sendable {
    public var settings: CharacterDrillSettings
    /// Everything that happened, in the order it was recorded here.
    public private(set) var events: [DrillEvent]
    /// Folded from `events`; not stored.
    public private(set) var progress: [String: CharacterProgress]
    public var scheduled: [ScheduledDrillItem]

    private enum CodingKeys: String, CodingKey {
        case settings, events, scheduled
    }

    public init(settings: CharacterDrillSettings = .default, events: [DrillEvent] = [], scheduled: [ScheduledDrillItem] = []) {
        self.settings = settings
        self.events = events
        self.progress = DrillEvent.fold(events)
        self.scheduled = scheduled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        settings = try container.decodeIfPresent(CharacterDrillSettings.self, forKey: .settings) ?? .default
        events = try container.decodeIfPresent([DrillEvent].self, forKey: .events) ?? []
        scheduled = try container.decodeIfPresent([ScheduledDrillItem].self, forKey: .scheduled) ?? []
        progress = DrillEvent.fold(events)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(settings, forKey: .settings)
        try container.encode(events, forKey: .events)
        try container.encode(scheduled, forKey: .scheduled)
    }

    public var learningCount: Int { progress.values.filter(\.isLearning).count }
    public var masteredCount: Int { progress.values.filter { $0.introducedAt != nil && $0.isRetired }.count }
    public var nextFireDate: Date? { scheduled.map(\.fireDate).min() }

    /// Items whose time has passed were delivered: shown characters count as
    /// seen, and an unanswered quiz still counts as asked.
    public mutating func commitDelivered(before now: Date) {
        let delivered = scheduled.filter { $0.fireDate <= now }
        guard !delivered.isEmpty else { return }
        scheduled.removeAll { $0.fireDate <= now }
        record(delivered.map { item in
            DrillEvent(kind: item.kind == .show ? .shown : .asked, character: item.character, date: item.fireDate)
        })
    }

    public mutating func recordAnswer(character: String, correct: Bool, at date: Date) {
        record([DrillEvent(kind: correct ? .correct : .incorrect, character: character, date: date)])
    }

    public mutating func markKnown(_ character: String, at date: Date) {
        record([DrillEvent(kind: .known, character: character, date: date)])
    }

    public mutating func reset(at date: Date) {
        record([DrillEvent(kind: .reset, character: "", date: date)])
    }

    /// Adds events from another device. Returns whether anything was new.
    @discardableResult
    public mutating func merge(_ incoming: [DrillEvent]) -> Bool {
        let known = Set(events.map(\.id))
        let fresh = incoming.filter { !known.contains($0.id) }
        guard !fresh.isEmpty else { return false }
        record(fresh)
        return true
    }

    private mutating func record(_ newEvents: [DrillEvent]) {
        events.append(contentsOf: newEvents)
        progress = DrillEvent.fold(events)
    }
}

// MARK: Planner

public struct DrillSlot: Equatable, Sendable {
    public let date: Date
    public let kind: DrillItemKind

    public init(date: Date, kind: DrillItemKind) {
        self.date = date
        self.kind = kind
    }
}

public struct PlannedDrillItem: Equatable, Sendable {
    public let slot: DrillSlot
    public let character: String
}

/// Deterministic schedule: character notifications at every show interval
/// inside the active hours, a quiz in place of one at every quiz interval.
public enum CharacterDrillPlanner {
    /// Upcoming slots strictly after `now`, at most `limit`.
    public static func slots(after now: Date, settings: CharacterDrillSettings, calendar: Calendar, limit: Int, maxDays: Int = 7) -> [DrillSlot] {
        guard limit > 0 else { return [] }
        let show = settings.effectiveShowInterval
        let quiz = settings.effectiveQuizInterval
        let window = settings.activeWindowMinutes
        let startHour = min(23, max(0, settings.activeStartHour))
        var result: [DrillSlot] = []
        let today = calendar.startOfDay(for: now)
        // Start a day early so a window that wraps past midnight is covered.
        for dayOffset in -1...maxDays {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: today),
                  let windowStart = calendar.date(bySettingHour: startHour, minute: 0, second: 0, of: day) else { continue }
            var minute = 0
            while minute < window {
                let date = windowStart.addingTimeInterval(TimeInterval(minute * 60))
                if date > now {
                    let isQuiz = settings.quizzesEnabled && minute > 0 && minute % quiz == 0
                    result.append(DrillSlot(date: date, kind: isQuiz ? .quiz : .show))
                    if result.count == limit { return result }
                }
                minute += show
            }
        }
        return result
    }

    /// Fills slots with characters. Show slots introduce up to the daily
    /// number of new characters in deck order, then repeat the least practised
    /// learning character. Quiz slots ask about a learning character with the
    /// weakest streak that was not just shown.
    public static func plan(
        slots: [DrillSlot],
        progress: [String: CharacterProgress],
        deck: [String],
        settings: CharacterDrillSettings,
        calendar: Calendar
    ) -> [PlannedDrillItem] {
        var simulated = progress
        var introducedPerDay: [Date: Int] = [:]
        for entry in progress.values where !entry.isKnown {
            guard let introduced = entry.introducedAt else { continue }
            introducedPerDay[calendar.startOfDay(for: introduced), default: 0] += 1
        }
        var deckIndex = 0
        var lastShown: String?
        var result: [PlannedDrillItem] = []
        let recentWindow = TimeInterval(settings.effectiveShowInterval * 60)

        func nextNewCharacter() -> String? {
            while deckIndex < deck.count {
                let candidate = deck[deckIndex]
                deckIndex += 1
                let entry = simulated[candidate]
                if entry?.introducedAt == nil && entry?.isKnown != true { return candidate }
            }
            return nil
        }

        for slot in slots {
            let learning = simulated.values.filter { entry in
                guard entry.isLearning, let introduced = entry.introducedAt else { return false }
                return introduced < slot.date
            }
            switch slot.kind {
            case .show:
                let day = calendar.startOfDay(for: slot.date)
                var chosen: String?
                if introducedPerDay[day, default: 0] < settings.newCharactersPerDay, let fresh = nextNewCharacter() {
                    chosen = fresh
                    introducedPerDay[day, default: 0] += 1
                } else {
                    let candidates = learning.count > 1 ? learning.filter { $0.character != lastShown } : learning
                    chosen = candidates.min { lhs, rhs in
                        let left = (lhs.timesShown + lhs.streak * 3, lhs.lastShownAt ?? .distantPast, lhs.character)
                        let right = (rhs.timesShown + rhs.streak * 3, rhs.lastShownAt ?? .distantPast, rhs.character)
                        return left < right
                    }?.character
                }
                guard let character = chosen else { continue }
                var entry = simulated[character] ?? CharacterProgress(character: character)
                if entry.introducedAt == nil { entry.introducedAt = slot.date }
                entry.timesShown += 1
                entry.lastShownAt = slot.date
                simulated[character] = entry
                lastShown = character
                result.append(PlannedDrillItem(slot: slot, character: character))
            case .quiz:
                let chosen = learning.min { lhs, rhs in
                    let left = (justShown(lhs, before: slot.date, within: recentWindow), lhs.streak, lhs.lastQuizzedAt ?? .distantPast, lhs.lastShownAt ?? .distantPast, lhs.character)
                    let right = (justShown(rhs, before: slot.date, within: recentWindow), rhs.streak, rhs.lastQuizzedAt ?? .distantPast, rhs.lastShownAt ?? .distantPast, rhs.character)
                    return left < right
                }
                guard let character = chosen?.character else { continue }
                simulated[character]?.lastQuizzedAt = slot.date
                result.append(PlannedDrillItem(slot: slot, character: character))
            }
        }
        return result
    }

    private static func justShown(_ entry: CharacterProgress, before date: Date, within window: TimeInterval) -> Int {
        guard let shown = entry.lastShownAt else { return 0 }
        return date.timeIntervalSince(shown) <= window ? 1 : 0
    }

    /// Personal characters first (in order, without repeats), then the
    /// frequency deck after skipping its most common entries. Characters
    /// without a gloss are dropped because they cannot be quizzed.
    public static func deck(personal: [String], skipMostCommon: Int, hasGloss: (String) -> Bool) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        let personalCharacters = personal.flatMap { text in
            text.unicodeScalars.filter(HanText.isHan).map { String($0) }
        }
        for character in personalCharacters + CommonHanCharacters.frequencyOrder.dropFirst(max(0, skipMostCommon)) {
            guard hasGloss(character), seen.insert(character).inserted else { continue }
            result.append(character)
        }
        return result
    }
}

// MARK: Answer checking

/// Lenient check of a typed English meaning against a Unihan gloss such as
/// "indeed, yes, right; to be; demonstrative pronoun, this, that".
public enum DrillAnswerChecker {
    private static let leadingFillers: Set<String> = ["to", "a", "an", "the", "be"]
    private static let ignoredWords: Set<String> = ["of", "and", "or", "in", "on", "for", "with", "used", "as", "kangxi", "radical", "surname", "variant", "etc"]

    /// The gloss split into normalized senses.
    public static func senses(of gloss: String) -> [String] {
        let withoutParentheses = gloss.replacingOccurrences(of: "\\([^)]*\\)", with: " ", options: .regularExpression)
        return withoutParentheses
            .split(whereSeparator: { ",;/".contains($0) })
            .map { normalize(String($0)) }
            .filter { !$0.isEmpty }
    }

    public static func isCorrect(_ answer: String, gloss: String) -> Bool {
        let typed = normalize(answer)
        guard !typed.isEmpty else { return false }
        let typedWords = typed.split(separator: " ").map(String.init)
        for sense in senses(of: gloss) {
            if matches(typed, sense) { return true }
            let senseWords = sense.split(separator: " ").map(String.init)
            // "possessive" for "possessive adjectival suffix".
            if typedWords.count == 1, senseWords.count > 1,
               senseWords.contains(where: { !ignoredWords.contains($0) && $0.count >= 4 && matches(typed, $0) }) {
                return true
            }
            // "a small cat" for "cat": the sense appears whole in a short answer.
            if senseWords.count == 1, !ignoredWords.contains(sense), sense.count >= 3,
               typedWords.count <= 3, typedWords.contains(where: { matches($0, sense) }) {
                return true
            }
        }
        return false
    }

    /// Lowercased, accents folded, punctuation removed, and a leading "to",
    /// "a", "an", "the" or "be" dropped.
    public static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let cleaned = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        var words = String(cleaned).split(separator: " ").map(String.init)
        while words.count > 1, let first = words.first, leadingFillers.contains(first) { words.removeFirst() }
        return words.joined(separator: " ")
    }

    private static func matches(_ typed: String, _ expected: String) -> Bool {
        if typed == expected { return true }
        if singular(typed) == singular(expected) { return true }
        let allowed = expected.count >= 8 ? 2 : (expected.count >= 5 ? 1 : 0)
        return allowed > 0 && editDistance(typed, expected, limit: allowed) <= allowed
    }

    private static func singular(_ word: String) -> String {
        guard word.count > 3 else { return word }
        if word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        if word.hasSuffix("es") && !word.hasSuffix("ses") { return String(word.dropLast(2)) }
        if word.hasSuffix("s") && !word.hasSuffix("ss") { return String(word.dropLast()) }
        return word
    }

    private static func editDistance(_ lhs: String, _ rhs: String, limit: Int) -> Int {
        let a = Array(lhs), b = Array(rhs)
        guard abs(a.count - b.count) <= limit else { return limit + 1 }
        var previous = Array(0...b.count)
        for i in 1...max(1, a.count) where !a.isEmpty {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...max(1, b.count) where !b.isEmpty {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }
}
