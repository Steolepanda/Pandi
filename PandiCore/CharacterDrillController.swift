import Combine
import Foundation
import UserNotifications

public enum DrillNotificationPermission: Equatable, Sendable {
    case notDetermined
    case allowed
    case denied
}

/// Runs the character drill with local notifications on iOS and macOS:
/// characters at a regular interval, and quizzes the user can answer by
/// typing a reply in the notification. Everything stays on the device; no
/// notification text leaves it.
///
/// Local notifications are planned ahead (iOS keeps at most 64 pending), so
/// the plan is refilled whenever the app runs, a notification is answered, or
/// settings change.
@MainActor
public final class CharacterDrillController: NSObject, ObservableObject {
    @Published public private(set) var state: CharacterDrillState
    @Published public private(set) var permission: DrillNotificationPermission = .notDetermined

    public static let identifierPrefix = "pandi.drill."
    static let stateKey = "Pandi.characterDrill.state"
    /// Leaves room under iOS's 64 pending notifications for feedback.
    static let maximumPending = 60

    enum Category {
        static let show = "pandi.drill.show"
        static let quiz = "pandi.drill.quiz"
        static let feedback = "pandi.drill.feedback"
    }

    enum Action {
        static let answer = "pandi.drill.answer"
        static let reveal = "pandi.drill.reveal"
        static let known = "pandi.drill.known"
    }

    enum PayloadKey {
        static let itemID = "pandiDrillItemID"
        static let kind = "pandiDrillKind"
        static let character = "pandiDrillCharacter"
        static let gloss = "pandiDrillGloss"
        static let pinyin = "pandiDrillPinyin"
    }

    private let defaults: UserDefaults
    private let center: UNUserNotificationCenter
    private let glossaryURL: URL?
    private let personalCharacters: @MainActor () -> [String]
    private let transliterator = PinyinTransliterator()
    private var glossaryTask: Task<[String: String], Never>?
    private var refreshTask: Task<Void, Never>?

    /// - Parameters:
    ///   - glossaryURL: The bundled `HanCharacterGlosses.tsv`.
    ///   - personalCharacters: Text whose Han characters are introduced
    ///     before the common-character deck, such as saved vocabulary.
    public init(
        defaults: UserDefaults = .standard,
        glossaryURL: URL?,
        center: UNUserNotificationCenter = .current(),
        personalCharacters: @escaping @MainActor () -> [String] = { [] }
    ) {
        self.defaults = defaults
        self.center = center
        self.glossaryURL = glossaryURL
        self.personalCharacters = personalCharacters
        if let data = defaults.data(forKey: Self.stateKey),
           let stored = try? JSONDecoder().decode(CharacterDrillState.self, from: data) {
            state = stored
        } else {
            state = CharacterDrillState()
        }
        super.init()
    }

    public var settings: CharacterDrillSettings { state.settings }

    /// Call once at launch, before the app finishes launching, so a reply
    /// that launches the app in the background reaches this controller.
    public func activate() {
        center.delegate = self
        center.setNotificationCategories(Self.categories)
        refresh()
    }

    public func updateSettings(_ change: (inout CharacterDrillSettings) -> Void) {
        var updated = state.settings
        change(&updated)
        guard updated != state.settings else { return }
        let turnedOn = updated.isEnabled && !state.settings.isEnabled
        state.settings = updated
        persist()
        if turnedOn {
            Task {
                await requestPermission()
                refresh()
            }
        } else {
            refresh()
        }
    }

    /// Refills the notification plan. Calls are serialized.
    public func refresh() {
        let previous = refreshTask
        refreshTask = Task {
            await previous?.value
            await reschedule()
        }
    }

    /// Waits for pending refreshes; used by tests and response handling.
    public func waitForRefresh() async {
        await refreshTask?.value
    }

    public func requestPermission() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        await updatePermission()
    }

    /// Sends a quiz right away about a character being learned (or the next
    /// new one), so the reply flow can be tried without waiting an hour.
    public func sendQuizNow() async {
        await updatePermission()
        guard permission == .allowed else { return }
        let glossary = await loadGlossary()
        let learning = state.progress.values
            .filter(\.isLearning)
            .sorted { ($0.streak, $0.lastQuizzedAt ?? .distantPast) < ($1.streak, $1.lastQuizzedAt ?? .distantPast) }
            .map(\.character)
        let fallback = currentDeck(glossary: glossary).first
        guard let character = learning.first ?? fallback, let gloss = glossary[character] else { return }
        let item = makeItem(kind: .quiz, character: character, gloss: gloss, fireDate: Date())
        try? await center.add(UNNotificationRequest(identifier: Self.identifierPrefix + "now." + item.id, content: content(for: item), trigger: nil))
    }

    public func resetProgress() {
        state.reset(at: Date())
        persist()
        notifyChange()
        refresh()
    }

    /// Called after any change to the event log, so sync can tell peers.
    public var onEventsChanged: (@MainActor () -> Void)?

    /// Events from a paired device. New ones change progress, so the plan is
    /// refilled.
    public func mergeEvents(_ incoming: [DrillEvent]) {
        guard state.merge(incoming) else { return }
        persist()
        notifyChange()
        refresh()
    }

    private func notifyChange() {
        onEventsChanged?()
    }

    // MARK: Scheduling

    private func reschedule() async {
        await updatePermission()
        let now = Date()
        let eventCount = state.events.count
        state.commitDelivered(before: now)
        if state.events.count != eventCount { notifyChange() }
        let pending = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix(Self.identifierPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        state.scheduled = []
        guard state.settings.isEnabled, permission == .allowed else {
            persist()
            return
        }

        let glossary = await loadGlossary()
        let deck = currentDeck(glossary: glossary)
        let calendar = Calendar.current
        let slots = CharacterDrillPlanner.slots(after: now, settings: state.settings, calendar: calendar, limit: Self.maximumPending)
        let plan = CharacterDrillPlanner.plan(slots: slots, progress: state.progress, deck: deck, settings: state.settings, calendar: calendar)
        let items = plan.compactMap { planned -> ScheduledDrillItem? in
            guard let gloss = glossary[planned.character] else { return nil }
            return makeItem(kind: planned.slot.kind, character: planned.character, gloss: gloss, fireDate: planned.slot.date)
        }
        state.scheduled = items
        persist()

        for item in items {
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: item.fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let request = UNNotificationRequest(identifier: Self.identifierPrefix + item.id, content: content(for: item), trigger: trigger)
            try? await center.add(request)
        }
    }

    private func currentDeck(glossary: [String: String]) -> [String] {
        CharacterDrillPlanner.deck(
            personal: personalCharacters(),
            skipMostCommon: state.settings.skipMostCommon,
            hasGloss: { glossary[$0] != nil }
        )
    }

    private func makeItem(kind: DrillItemKind, character: String, gloss: String, fireDate: Date) -> ScheduledDrillItem {
        ScheduledDrillItem(
            kind: kind,
            character: character,
            gloss: Self.shortened(gloss),
            pinyin: transliterator.pinyin(for: character) ?? "",
            fireDate: fireDate
        )
    }

    private func loadGlossary() async -> [String: String] {
        if let glossaryTask { return await glossaryTask.value }
        let url = glossaryURL
        let task = Task.detached(priority: .utility) { () -> [String: String] in
            guard let url else { return [:] }
            return HanGlossaryParser.parse(contentsOf: url)
        }
        glossaryTask = task
        return await task.value
    }

    private func updatePermission() async {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: permission = .allowed
        case .denied: permission = .denied
        default: permission = .notDetermined
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: Self.stateKey)
    }

    // MARK: Notification content

    private func content(for item: ScheduledDrillItem) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.threadIdentifier = "pandi.drill"
        content.userInfo = [
            PayloadKey.itemID: item.id,
            PayloadKey.kind: item.kind.rawValue,
            PayloadKey.character: item.character,
            PayloadKey.gloss: item.gloss,
            PayloadKey.pinyin: item.pinyin
        ]
        switch item.kind {
        case .show:
            content.title = item.pinyin.isEmpty ? item.character : "\(item.character) · \(item.pinyin)"
            content.body = item.gloss
            content.categoryIdentifier = Category.show
        case .quiz:
            content.title = "Pandi quiz"
            content.body = "What does \(item.character) mean? Reply with the English meaning."
            content.categoryIdentifier = Category.quiz
            content.sound = .default
        }
        return content
    }

    private static var categories: Set<UNNotificationCategory> {
        let known = UNNotificationAction(identifier: Action.known, title: "I know this", options: [])
        let answer = UNTextInputNotificationAction(
            identifier: Action.answer,
            title: "Answer",
            options: [],
            textInputButtonTitle: "Check",
            textInputPlaceholder: "Meaning in English"
        )
        let reveal = UNNotificationAction(identifier: Action.reveal, title: "Show answer", options: [])
        return [
            UNNotificationCategory(identifier: Category.show, actions: [known], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: Category.quiz, actions: [answer, reveal], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: Category.feedback, actions: [known], intentIdentifiers: [], options: [])
        ]
    }

    static func shortened(_ gloss: String, limit: Int = 70) -> String {
        guard gloss.count > limit else { return gloss }
        let prefix = gloss.prefix(limit)
        let cut = prefix.lastIndex(where: { ",;".contains($0) }) ?? prefix.endIndex
        return String(gloss[..<cut]).trimmingCharacters(in: .whitespaces) + "…"
    }

    // MARK: Responses

    struct Payload: Sendable {
        let itemID: String
        let kind: DrillItemKind
        let character: String
        let gloss: String
        let pinyin: String

        init?(userInfo: [AnyHashable: Any]) {
            guard let itemID = userInfo[PayloadKey.itemID] as? String,
                  let kindValue = userInfo[PayloadKey.kind] as? String,
                  let kind = DrillItemKind(rawValue: kindValue),
                  let character = userInfo[PayloadKey.character] as? String,
                  let gloss = userInfo[PayloadKey.gloss] as? String else { return nil }
            self.itemID = itemID
            self.kind = kind
            self.character = character
            self.gloss = gloss
            self.pinyin = userInfo[PayloadKey.pinyin] as? String ?? ""
        }
    }

    func handle(action: String, payload: Payload, answer: String?) async {
        let now = Date()
        switch action {
        case Action.answer:
            let typed = answer?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let correct = DrillAnswerChecker.isCorrect(typed, gloss: payload.gloss)
            state.recordAnswer(character: payload.character, correct: correct, at: now)
            persist()
            await postFeedback(payload: payload, typed: typed, correct: correct)
        case Action.reveal:
            state.recordAnswer(character: payload.character, correct: false, at: now)
            persist()
            await postFeedback(payload: payload, typed: nil, correct: false)
        case Action.known:
            state.markKnown(payload.character, at: now)
            persist()
        default:
            return
        }
        notifyChange()
        refresh()
        await waitForRefresh()
    }

    private func postFeedback(payload: Payload, typed: String?, correct: Bool) async {
        let content = UNMutableNotificationContent()
        content.threadIdentifier = "pandi.drill"
        let reading = payload.pinyin.isEmpty ? payload.character : "\(payload.character) (\(payload.pinyin))"
        if correct {
            let streak = state.progress[payload.character]?.streak ?? 1
            content.title = "✓ Correct"
            content.body = "\(reading) means \(payload.gloss)."
                + (streak >= CharacterProgress.masteryStreak ? " Mastered — it leaves the rotation." : "")
        } else {
            content.title = typed.map { $0.isEmpty ? "Answer" : "Not quite — you wrote “\($0)”" } ?? "Answer"
            content.body = "\(reading) means \(payload.gloss). It will come back soon."
            content.categoryIdentifier = Category.feedback
            content.userInfo = [
                PayloadKey.itemID: payload.itemID,
                PayloadKey.kind: DrillItemKind.show.rawValue,
                PayloadKey.character: payload.character,
                PayloadKey.gloss: payload.gloss,
                PayloadKey.pinyin: payload.pinyin
            ]
        }
        let request = UNNotificationRequest(identifier: "pandi.feedback." + UUID().uuidString, content: content, trigger: nil)
        try? await center.add(request)
    }
}

extension CharacterDrillController: UNUserNotificationCenterDelegate {
    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard let payload = Payload(userInfo: response.notification.request.content.userInfo) else { return }
        let action = response.actionIdentifier
        let answer = (response as? UNTextInputNotificationResponse)?.userText
        await handle(action: action, payload: payload, answer: answer)
    }
}
