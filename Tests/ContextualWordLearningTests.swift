import XCTest
@testable import Pandi
import PandiCore

final class ContextualWordLearningTests: XCTestCase {
    func testSelectionFirstRouteUsesNativeSelectionOnlyWhenAccessibleAndPresent() {
        let selection = SelectedTextSnapshot(text: "ice-cream", context: nil, anchor: nil)

        guard case .native = SelectionFirstRoute.resolve(accessibilityTrusted: true, selection: selection) else {
            return XCTFail("A readable native selection should bypass region capture.")
        }
        guard case .screenRegion = SelectionFirstRoute.resolve(accessibilityTrusted: false, selection: selection) else {
            return XCTFail("Without Accessibility permission, learning should use the screen-region flow.")
        }
        guard case .screenRegion = SelectionFirstRoute.resolve(accessibilityTrusted: true, selection: nil) else {
            return XCTFail("Without a native selection, learning should use the screen-region flow.")
        }
        guard case .screenRegion = SelectionFirstRoute.resolve(
            accessibilityTrusted: true,
            selection: SelectedTextSnapshot(text: "   ", context: nil, anchor: nil)
        ) else {
            return XCTFail("An empty native selection should use the screen-region flow.")
        }
    }

    func testUTF16RangeKeepsEmojiAndReplacesOnlySelectedWord() throws {
        let sentence = "😀cafe\u{301} 我很喜欢吃 ice-cream 呀！"
        let range = (sentence as NSString).range(of: "ice-cream")
        let context = try XCTUnwrap(LearningContextExtractor.extract(
            from: sentence,
            focusRange: range,
            provenance: .accessibility
        ))

        XCTAssertEqual(context.focusText, "ice-cream")
        XCTAssertEqual(context.text, sentence)
        XCTAssertEqual(context.replacingFocus(with: "冰淇淋"), "😀cafe\u{301} 我很喜欢吃 冰淇淋 呀！")
    }

    func testRepeatedWordUsesSuppliedRangeInsteadOfFirstOccurrence() throws {
        let sentence = "我等bank后再去bank取钱。"
        let value = sentence as NSString
        let first = value.range(of: "bank")
        let second = value.range(of: "bank", options: [], range: NSRange(location: NSMaxRange(first), length: value.length - NSMaxRange(first)))
        let context = try XCTUnwrap(LearningContextExtractor.extract(
            from: sentence,
            focusRange: second,
            provenance: .accessibility
        ))

        XCTAssertEqual(context.replacingFocus(with: "银行"), "我等bank后再去银行取钱。")
    }

    func testContextWindowIsBoundedWithoutClippingFocus() throws {
        let before = String(repeating: "你", count: 430)
        let after = String(repeating: "好", count: 430)
        let sentence = before + "ice-cream" + after
        let range = (sentence as NSString).range(of: "ice-cream")
        let context = try XCTUnwrap(LearningContextExtractor.extract(
            from: sentence,
            focusRange: range,
            provenance: .accessibility
        ))

        XCTAssertLessThanOrEqual((context.text as NSString).length, LearningContextExtractor.maximumContextLength)
        XCTAssertTrue(context.isTruncated)
        XCTAssertEqual(context.focusText, "ice-cream")
    }

    func testMultiwordFocusAndParagraphBoundaryArePreserved() throws {
        let sentence = "我很喜欢吃 ice-cream cake！\n下一段有 milk。"
        let range = (sentence as NSString).range(of: "ice-cream cake")
        let context = try XCTUnwrap(LearningContextExtractor.extract(
            from: sentence,
            focusRange: range,
            provenance: .accessibility
        ))

        XCTAssertEqual(context.focusText, "ice-cream cake")
        XCTAssertFalse(context.text.contains("下一段"))
        XCTAssertEqual(context.replacingFocus(with: "冰淇淋蛋糕"), "我很喜欢吃 冰淇淋蛋糕！")
    }

    func testComposedCharacterCannotBeSplitIntoAWordFocus() {
        let sentence = "😀我很喜欢吃ice-cream。"
        let emojiRange = (sentence as NSString).range(of: "😀")
        XCTAssertFalse(LearningContextExtractor.isEligibleEnglishFocus("😀"))
        XCTAssertNil(LearningContextExtractor.extract(
            from: sentence,
            focusRange: emojiRange,
            provenance: .accessibility
        ))
    }

    func testInvalidAndPartiallyComposedRangesFailSafely() {
        let sentence = "我喝cafe\u{301}再吃ice-cream。"
        let prefixLength = (sentence as NSString).range(of: "我喝").length
        let splitAccent = NSRange(location: prefixLength + 3, length: 1)
        XCTAssertNil(LearningContextExtractor.extract(
            from: sentence,
            focusRange: splitAccent,
            provenance: .accessibility
        ))
        let beyondEnd = NSRange(location: (sentence as NSString).length + 1, length: 2)
        XCTAssertFalse(LearningContextExtractor.isComposedRange(beyondEnd, in: sentence))
    }

    func testWholeSentenceFallbackFindsOnlyOneEnglishPhrase() throws {
        let sentence = "我很喜欢吃ice-cream。"
        let focus = try XCTUnwrap(LearningContextExtractor.uniqueEnglishFocus(in: sentence))
        XCTAssertEqual((sentence as NSString).substring(with: focus), "ice-cream")
        XCTAssertNil(LearningContextExtractor.uniqueEnglishFocus(in: "我喜欢bank和light。"))
    }

    func testOCRContextRejectsRepeatedTargetButAcceptsUniqueWholeSentence() throws {
        let bounds = CGRect(x: 10, y: 10, width: 260, height: 28)
        let repeated = OCRTextBlock(observations: [], text: "bank之间有bank", bounds: bounds, confidence: 0.9, coherence: 0.9)
        XCTAssertNil(LearningContextExtractor.contextFromOCR(
            selectedText: "bank",
            selectionBounds: bounds,
            blocks: [repeated]
        ))

        let overlapping = OCRTextBlock(observations: [], text: "banana", bounds: bounds, confidence: 0.9, coherence: 0.9)
        XCTAssertNil(LearningContextExtractor.contextFromOCR(
            selectedText: "ana",
            selectionBounds: bounds,
            blocks: [overlapping]
        ))

        let sentence = "我很喜欢吃ice-cream。"
        let oneLine = OCRTextBlock(observations: [], text: sentence, bounds: bounds, confidence: 0.9, coherence: 0.9)
        let context = try XCTUnwrap(LearningContextExtractor.contextFromOCR(
            selectedText: sentence,
            selectionBounds: bounds,
            blocks: [oneLine]
        ))
        XCTAssertEqual(context.focusText, "ice-cream")
        XCTAssertEqual(context.replacingFocus(with: "冰淇淋"), "我很喜欢吃冰淇淋。")

        let adjacentColumn = OCRTextBlock(observations: [], text: sentence, bounds: CGRect(x: 400, y: 10, width: 260, height: 28), confidence: 0.9, coherence: 0.9)
        XCTAssertNil(LearningContextExtractor.contextFromOCR(
            selectedText: sentence,
            selectionBounds: CGRect(x: 0, y: 0, width: 700, height: 60),
            blocks: [oneLine, adjacentColumn]
        ))
    }

    func testContextualPlannerFixesChineseTargetAndRejectsJapaneseContext() throws {
        let module = ModuleKnowledge(
            moduleID: ModuleID("general"),
            moduleName: "General",
            targetLanguage: "zh-Hans",
            supportedSourceLanguages: ["en", "zh-Hans"],
            glossary: [],
            moduleContext: []
        )
        let sentence = "我去bank取钱。"
        let context = try XCTUnwrap(LearningContextExtractor.extract(
            from: sentence,
            focusRange: (sentence as NSString).range(of: "bank"),
            provenance: .accessibility
        ))
        let request = LearningRequest(
            text: "bank",
            knowledge: module,
            source: .nativeSelection,
            context: context,
            intent: .contextualWord
        )
        XCTAssertEqual(ContextualWordPlanner.plan(for: request)?.targetLanguage, "zh-Hans")

        let japanese = "私はbankへ行く。"
        let japaneseContext = try XCTUnwrap(LearningContextExtractor.extract(
            from: japanese,
            focusRange: (japanese as NSString).range(of: "bank"),
            provenance: .accessibility
        ))
        let japaneseRequest = LearningRequest(
            text: "bank",
            knowledge: module,
            source: .nativeSelection,
            context: japaneseContext,
            intent: .contextualWord
        )
        XCTAssertNil(ContextualWordPlanner.plan(for: japaneseRequest))
    }

    func testOrdinaryLearningDoesNotCreateContextualPlan() throws {
        let module = ModuleKnowledge(
            moduleID: ModuleID("general"),
            moduleName: "General",
            targetLanguage: "zh-Hans",
            supportedSourceLanguages: ["en", "zh-Hans"],
            glossary: [],
            moduleContext: []
        )
        let sentence = "我很喜欢吃ice-cream。"
        let context = try XCTUnwrap(LearningContextExtractor.extract(
            from: sentence,
            focusRange: (sentence as NSString).range(of: "ice-cream"),
            provenance: .accessibility
        ))
        let response = LocalLearningEngine(nativeLanguage: "en").analyse(LearningRequest(
            text: "ice-cream",
            knowledge: module,
            source: .nativeSelection,
            context: context
        ))
        XCTAssertNil(response.contextualWordPlan)
        XCTAssertEqual(response.translationPlan?.targetLanguage, "zh-Hans")
    }

    func testContextualSuggestionValidationBoundsOutputAndDeduplicatesAlternatives() throws {
        let module = ModuleKnowledge(
            moduleID: ModuleID("general"),
            moduleName: "General",
            targetLanguage: "zh-Hans",
            supportedSourceLanguages: ["en", "zh-Hans"],
            glossary: [],
            moduleContext: []
        )
        let sentence = "我去bank取钱。"
        let context = try XCTUnwrap(LearningContextExtractor.extract(
            from: sentence,
            focusRange: (sentence as NSString).range(of: "bank"),
            provenance: .accessibility
        ))
        let request = LearningRequest(
            text: "bank",
            knowledge: module,
            source: .nativeSelection,
            context: context,
            intent: .contextualWord
        )
        let plan = try XCTUnwrap(ContextualWordPlanner.plan(for: request))
        let result = try ContextualWordSuggestionValidator.validate(
            replacement: "银行",
            meaningInEnglish: "a financial institution",
            alternatives: ["银行", "河岸", "`unsupported`"],
            needsMoreContext: true,
            preserveOriginal: false,
            plan: plan
        )

        XCTAssertEqual(result.alternatives, ["河岸"])
        XCTAssertTrue(result.needsMoreContext)
        XCTAssertThrowsError(try ContextualWordSuggestionValidator.validate(
            replacement: "銀行",
            meaningInEnglish: "a financial institution",
            alternatives: [],
            needsMoreContext: false,
            preserveOriginal: false,
            plan: plan
        ))
        XCTAssertThrowsError(try ContextualWordSuggestionValidator.validate(
            replacement: "银行\n解释",
            meaningInEnglish: "a financial institution",
            alternatives: [],
            needsMoreContext: false,
            preserveOriginal: false,
            plan: plan
        ))
        XCTAssertThrowsError(try ContextualWordSuggestionValidator.validate(
            replacement: "银行 financial institution",
            meaningInEnglish: "a financial institution",
            alternatives: [],
            needsMoreContext: false,
            preserveOriginal: false,
            plan: plan
        ))
        XCTAssertThrowsError(try ContextualWordSuggestionValidator.validate(
            replacement: "银行銀行",
            meaningInEnglish: "a financial institution",
            alternatives: [],
            needsMoreContext: false,
            preserveOriginal: false,
            plan: plan
        ))
    }
}
