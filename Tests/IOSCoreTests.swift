import XCTest
import PandiCore

final class IOSCoreTests: XCTestCase {
    private let analyzer = TypingContextAnalyzer()
    private var generalKnowledge: ModuleKnowledge {
        ModuleKnowledgeBuilder.build(activeModule: BuiltInModules.general, modules: [BuiltInModules.general, BuiltInModules.musicProduction])
    }

    private func suggestion(
        _ text: String,
        after: String = "",
        selected: String? = nil,
        knowledge: ModuleKnowledge? = nil
    ) -> VocabularySuggestion? {
        analyzer.analyze(
            TypingContextSnapshot(beforeInput: text, afterInput: after, selectedText: selected, documentIdentifier: "test-document"),
            knowledge: knowledge ?? generalKnowledge
        )
    }

    func testIceCreamCodeSwitchAndPinyin() {
        let result = suggestion("我很喜欢吃ice cream")
        XCTAssertEqual(result?.originalText, "ice cream")
        XCTAssertEqual(result?.replacement, "冰淇淋")
        XCTAssertEqual(result?.pinyin, "bīng qí lín")
        XCTAssertTrue(result?.exampleSentence.contains("我很喜欢吃冰淇淋") == true)
    }

    func testEverydayAcceptanceVocabulary() {
        XCTAssertEqual(suggestion("我想喝coffee")?.replacement, "咖啡")
        XCTAssertEqual(suggestion("我喜欢吃chocolate")?.replacement, "巧克力")
        XCTAssertEqual(suggestion("我想买一个computer")?.replacement, "电脑")
        XCTAssertEqual(suggestion("这个music很好听")?.replacement, "音乐")
        XCTAssertEqual(suggestion("我想喝iced coffee")?.originalText, "iced coffee")
        XCTAssertEqual(suggestion("我想喝iced coffee")?.replacement, "冰咖啡")
    }

    func testContextualPastTensePhraseIsExplicit() {
        let result = suggestion("我昨天went to海边")
        XCTAssertEqual(result?.originalText, "went to")
        XCTAssertEqual(result?.replacement, "去了")
        XCTAssertTrue(result?.meaning.contains("Contextual phrase") == true)
    }

    func testChineseLanguageAndPinyinComposition() {
        XCTAssertEqual(suggestion("我正在学习Chinese")?.replacement, "中文")
        let pinyin = PinyinCompositionEngine()
        XCTAssertEqual(pinyin.candidates(for: "wo").first, "我")
        XCTAssertEqual(pinyin.candidates(for: "hen").first, "很")
        XCTAssertEqual(pinyin.candidates(for: "xihuan").first, "喜欢")
        XCTAssertEqual(pinyin.candidates(for: "chi").first, "吃")
    }

    func testUnknownBrandAndNonCodeSwitchesAreSuppressed() {
        XCTAssertNil(suggestion("我在使用Ableton Live"))
        XCTAssertNil(suggestion("我喜欢吃冰淇淋"))
        XCTAssertNil(suggestion("I like ice cream"))
        XCTAssertNil(suggestion("我想喝hen"))
        XCTAssertNil(suggestion("我打开www.ableton.com"))
    }

    func testUnimplementedSourceLanguageDoesNotUseEnglishDictionary() {
        let snapshot = TypingContextSnapshot(beforeInput: "我想喝coffee", afterInput: "", selectedText: nil, documentIdentifier: "test-document")
        XCTAssertNil(analyzer.analyze(snapshot, knowledge: generalKnowledge, sourceLanguage: "fr"))
    }

    func testMusicModuleTakesPriorityForDomainVocabulary() {
        let modules = [BuiltInModules.general, BuiltInModules.musicProduction]
        let generalResult = suggestion("我在使用track")
        let musicKnowledge = ModuleKnowledgeBuilder.build(activeModule: BuiltInModules.musicProduction, modules: modules)
        let musicResult = suggestion("我在使用track", knowledge: musicKnowledge)

        XCTAssertNil(generalResult)
        XCTAssertEqual(musicResult?.replacement, "轨道")
        XCTAssertEqual(musicResult?.source, .activeModule)
    }

    func testEmojiPunctuationAndGraphemeReplacementRange() {
        let input = "👩🏽‍💻 我很喜欢吃ice cream，真的！"
        let result = suggestion(input)
        XCTAssertEqual(result?.originalText, "ice cream")
        XCTAssertEqual(result?.replacement, "冰淇淋")

        guard let result,
              let plan = SafeTextReplacementPlanner.makePlan(
                for: result,
                currentSnapshot: TypingContextSnapshot(beforeInput: input, afterInput: "", selectedText: nil, documentIdentifier: "test-document")
              ) else {
            return XCTFail("Expected a safe replacement plan for the exact current snapshot")
        }

        XCTAssertEqual(plan.originalText, "ice cream")
        XCTAssertEqual(plan.deleteCharacterCount, "ice cream".count)
        XCTAssertTrue(plan.expectedAfterPrefix.hasPrefix("，真的！"))
    }

    func testCursorAdjustmentIsReportedInGraphemesAndUTF16() {
        let input = "我很喜欢吃ice cream👩🏽‍💻"
        guard let result = suggestion(input),
              let plan = SafeTextReplacementPlanner.makePlan(
                for: result,
                currentSnapshot: TypingContextSnapshot(beforeInput: input, afterInput: "", selectedText: nil, documentIdentifier: "test-document")
              ) else {
            return XCTFail("Expected a safe replacement plan with an emoji after the target")
        }

        XCTAssertEqual(plan.cursorAdjustment, -1)
        XCTAssertEqual(plan.cursorAdjustmentUTF16, -("👩🏽‍💻" as NSString).length)
    }

    func testStaleTextOrDocumentIdentifierCannotCreateReplacementPlan() {
        guard let result = suggestion("我很喜欢吃ice cream") else {
            return XCTFail("Expected the ice cream suggestion")
        }

        let edited = TypingContextSnapshot(beforeInput: "我很喜欢吃ice cakes", afterInput: "", selectedText: nil, documentIdentifier: "test-document")
        let otherDocument = TypingContextSnapshot(beforeInput: "我很喜欢吃ice cream", afterInput: "", selectedText: nil, documentIdentifier: "another-document")
        XCTAssertNil(SafeTextReplacementPlanner.makePlan(for: result, currentSnapshot: edited))
        XCTAssertNil(SafeTextReplacementPlanner.makePlan(for: result, currentSnapshot: otherDocument))
    }

    func testSelectedPhraseIsOnlyReplaceableWhileStillSelected() {
        let snapshot = TypingContextSnapshot(beforeInput: "我很喜欢吃", afterInput: "，真的！", selectedText: "ice cream", documentIdentifier: "test-document")
        guard let result = analyzer.analyze(snapshot, knowledge: generalKnowledge),
              let plan = SafeTextReplacementPlanner.makePlan(for: result, currentSnapshot: snapshot) else {
            return XCTFail("Expected an exact selected phrase to be replaceable")
        }
        XCTAssertTrue(plan.isSelectedText)

        let moved = TypingContextSnapshot(beforeInput: "我很喜欢吃ice cream", afterInput: "，真的！", selectedText: nil, documentIdentifier: "test-document")
        XCTAssertFalse(SafeTextReplacementPlanner.validatesCurrentSnapshot(moved, for: plan))
    }

    func testLearningHistoryDoesNotTreatAcceptanceAsRecall() {
        let result = suggestion("我想喝coffee")!
        var ledger = VocabularyLedger()
        ledger.record(.suggestionShown, suggestion: result, moduleID: "general", at: Date(timeIntervalSince1970: 100))
        ledger.record(.suggestionAccepted, suggestion: result, moduleID: "general", at: Date(timeIntervalSince1970: 101))

        XCTAssertEqual(ledger.state(for: result.vocabularyID)?.encounterCount, 1)
        XCTAssertEqual(ledger.state(for: result.vocabularyID)?.successfulRecallCount, 0)

        ledger.record(.saved, suggestion: result, moduleID: "general", at: Date(timeIntervalSince1970: 102))
        XCTAssertEqual(ledger.reviewQueue.first?.chinese, "咖啡")
    }

    func testCapitalizesOnlyAtSentenceStarts() {
        for text in ["", " ", "Hello.\n", "Done. ", "Really?  ", "He said “no.” ", "我喜欢。", "好！"] {
            XCTAssertTrue(SentenceCapitalization.startsSentence(after: text), text)
        }
        for text in ["as ", "ice", "3.", "Hello, ", "我很喜欢吃", "我很喜欢吃 ", "Hi"] {
            XCTAssertFalse(SentenceCapitalization.startsSentence(after: text), text)
        }
    }
}
