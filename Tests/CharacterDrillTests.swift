import XCTest
import PandiCore

final class CharacterDrillTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    // MARK: Answer checking

    func testAcceptsAnySenseOfTheGloss() {
        let gloss = "indeed, yes, right; to be; demonstrative pronoun, this, that"
        XCTAssertTrue(DrillAnswerChecker.isCorrect("to be", gloss: gloss))
        XCTAssertTrue(DrillAnswerChecker.isCorrect("Yes!", gloss: gloss))
        XCTAssertTrue(DrillAnswerChecker.isCorrect("pronoun", gloss: gloss))
        XCTAssertFalse(DrillAnswerChecker.isCorrect("dog", gloss: gloss))
        XCTAssertFalse(DrillAnswerChecker.isCorrect("", gloss: gloss))
    }

    func testToleratesArticlesPluralsAndSmallTypos() {
        XCTAssertTrue(DrillAnswerChecker.isCorrect("a cat", gloss: "cat"))
        XCTAssertTrue(DrillAnswerChecker.isCorrect("cats", gloss: "cat"))
        XCTAssertTrue(DrillAnswerChecker.isCorrect("small cat", gloss: "cat"))
        XCTAssertTrue(DrillAnswerChecker.isCorrect("excelent", gloss: "good, excellent, fine; well"))
        XCTAssertTrue(DrillAnswerChecker.isCorrect("center", gloss: "central; center, middle; in the midst of; hit (target)"))
        XCTAssertTrue(DrillAnswerChecker.isCorrect("hit", gloss: "central; center, middle; in the midst of; hit (target)"))
        XCTAssertFalse(DrillAnswerChecker.isCorrect("car", gloss: "cat"))
        XCTAssertFalse(DrillAnswerChecker.isCorrect("radical", gloss: "dog; KangXi radical 94"))
    }

    // MARK: Slots

    func testSlotsStayInsideActiveHoursAndPutQuizzesOnTheHour() {
        let settings = CharacterDrillSettings(isEnabled: true, showIntervalMinutes: 20, quizIntervalMinutes: 60, activeStartHour: 9, activeEndHour: 12)
        let slots = CharacterDrillPlanner.slots(after: date(8, 8), settings: settings, calendar: calendar, limit: 20)
        let firstDay = slots.filter { calendar.isDate($0.date, inSameDayAs: date(8, 0)) }
        XCTAssertEqual(firstDay.count, 9)
        XCTAssertEqual(firstDay.first, DrillSlot(date: date(8, 9), kind: .show))
        XCTAssertEqual(firstDay.filter { $0.kind == .quiz }.map(\.date), [date(8, 10), date(8, 11)])
        XCTAssertEqual(firstDay.last?.date, date(8, 11, 40))
        XCTAssertEqual(slots[9].date, date(9, 9), "Continues on the next day")
    }

    func testSlotsStartAfterNowAndRespectTheLimit() {
        let settings = CharacterDrillSettings(isEnabled: true, showIntervalMinutes: 15)
        let slots = CharacterDrillPlanner.slots(after: date(8, 10, 5), settings: settings, calendar: calendar, limit: 4)
        XCTAssertEqual(slots.map(\.date), [date(8, 10, 15), date(8, 10, 30), date(8, 10, 45), date(8, 11)])
        XCTAssertEqual(slots.last?.kind, .quiz)
    }

    func testQuizIntervalIsRoundedToAMultipleOfTheShowInterval() {
        XCTAssertEqual(CharacterDrillSettings(showIntervalMinutes: 20, quizIntervalMinutes: 30).effectiveQuizInterval, 40)
        XCTAssertEqual(CharacterDrillSettings(showIntervalMinutes: 30, quizIntervalMinutes: 30).effectiveQuizInterval, 60)
        XCTAssertEqual(CharacterDrillSettings(showIntervalMinutes: 20).validQuizIntervalChoices, [60, 120])
    }

    func testOvernightWindowWrapsPastMidnight() {
        let settings = CharacterDrillSettings(isEnabled: true, showIntervalMinutes: 30, quizzesEnabled: false, activeStartHour: 22, activeEndHour: 1)
        let slots = CharacterDrillPlanner.slots(after: date(8, 23, 10), settings: settings, calendar: calendar, limit: 10)
        XCTAssertEqual(slots.prefix(4).map(\.date), [date(8, 23, 30), date(9, 0), date(9, 0, 30), date(9, 22)])
    }

    // MARK: Planning

    func testIntroducesNewCharactersUpToTheDailyLimitThenRepeats() {
        let settings = CharacterDrillSettings(isEnabled: true, showIntervalMinutes: 20, quizzesEnabled: false, newCharactersPerDay: 2)
        let slots = CharacterDrillPlanner.slots(after: date(8, 8), settings: settings, calendar: calendar, limit: 5)
        let plan = CharacterDrillPlanner.plan(slots: slots, progress: [:], deck: ["猫", "狗", "鸟"], settings: settings, calendar: calendar)
        XCTAssertEqual(plan.map(\.character), ["猫", "狗", "猫", "狗", "猫"])
    }

    func testQuizAsksALearningCharacterThatWasNotJustShown() {
        let settings = CharacterDrillSettings(isEnabled: true, showIntervalMinutes: 20, quizIntervalMinutes: 60, newCharactersPerDay: 5)
        let slots = CharacterDrillPlanner.slots(after: date(8, 8), settings: settings, calendar: calendar, limit: 4)
        let plan = CharacterDrillPlanner.plan(slots: slots, progress: [:], deck: ["猫", "狗", "鸟"], settings: settings, calendar: calendar)
        XCTAssertEqual(plan.map(\.slot.kind), [.show, .show, .show, .quiz])
        XCTAssertEqual(plan.last?.character, "猫")
    }

    func testKnownAndMasteredCharactersAreSkipped() {
        let settings = CharacterDrillSettings(isEnabled: true, quizzesEnabled: false, newCharactersPerDay: 5)
        let progress = [
            "猫": CharacterProgress(character: "猫", introducedAt: date(7, 9), isKnown: true),
            "狗": CharacterProgress(character: "狗", introducedAt: date(7, 9), streak: CharacterProgress.masteryStreak)
        ]
        let slots = CharacterDrillPlanner.slots(after: date(8, 8), settings: settings, calendar: calendar, limit: 1)
        let plan = CharacterDrillPlanner.plan(slots: slots, progress: progress, deck: ["猫", "狗", "鸟"], settings: settings, calendar: calendar)
        XCTAssertEqual(plan.map(\.character), ["鸟"])
    }

    func testDeckPutsPersonalCharactersFirstAndDropsUnglossed() {
        let deck = CharacterDrillPlanner.deck(personal: ["咖啡", "ice 猫"], skipMostCommon: 0) { $0 != "啡" }
        XCTAssertEqual(Array(deck.prefix(3)), ["咖", "猫", "的"])
        XCTAssertFalse(deck.contains("啡"))
        XCTAssertEqual(Set(deck).count, deck.count)
        let skipped = CharacterDrillPlanner.deck(personal: [], skipMostCommon: 100) { _ in true }
        XCTAssertFalse(skipped.contains("的"))
    }

    // MARK: Progress

    func testDeliveredItemsAreCommittedAndAnswersUpdateTheStreak() {
        var state = CharacterDrillState(scheduled: [
            ScheduledDrillItem(kind: .show, character: "猫", gloss: "cat", pinyin: "māo", fireDate: date(8, 9)),
            ScheduledDrillItem(kind: .show, character: "狗", gloss: "dog", pinyin: "gǒu", fireDate: date(8, 11))
        ])
        state.commitDelivered(before: date(8, 10))
        XCTAssertEqual(state.progress["猫"]?.timesShown, 1)
        XCTAssertEqual(state.progress["猫"]?.introducedAt, date(8, 9))
        XCTAssertNil(state.progress["狗"])
        XCTAssertEqual(state.scheduled.map(\.character), ["狗"])

        state.recordAnswer(character: "猫", correct: true, at: date(8, 10))
        state.recordAnswer(character: "猫", correct: true, at: date(8, 11))
        XCTAssertEqual(state.learningCount, 1)
        state.recordAnswer(character: "猫", correct: true, at: date(8, 12))
        XCTAssertTrue(state.progress["猫"]?.isMastered == true)
        XCTAssertEqual(state.learningCount, 0)
        XCTAssertEqual(state.masteredCount, 1)

        state.recordAnswer(character: "猫", correct: false, at: date(8, 13))
        XCTAssertEqual(state.progress["猫"]?.streak, 0)
        XCTAssertEqual(state.progress["猫"]?.incorrectCount, 1)
    }

    func testSettingsDecodeWithMissingKeys() throws {
        let data = Data(#"{"isEnabled":true,"showIntervalMinutes":15}"#.utf8)
        let settings = try JSONDecoder().decode(CharacterDrillSettings.self, from: data)
        XCTAssertTrue(settings.isEnabled)
        XCTAssertEqual(settings.showIntervalMinutes, 15)
        XCTAssertEqual(settings.quizIntervalMinutes, 60)
    }
}
