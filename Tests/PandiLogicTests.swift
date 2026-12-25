import AVFoundation
import XCTest
import Carbon.HIToolbox
@testable import Pandi
import PandiCore

@MainActor
final class PandiLogicTests: XCTestCase {
    func testMenuItemNormalizationKeepsCommandAndHelpSeparate() {
        let snapshot = snapshot(role: "AXMenuItem", title: "Delete", help: "Deletes the selected item.", value: "0")
        let fields = AXSemanticNormalizer().normalize(snapshot)
        XCTAssertEqual(fields.kind, .menuItem)
        XCTAssertEqual(fields.primaryText, "Delete")
        XCTAssertEqual(fields.helpText, "Deletes the selected item.")
        XCTAssertNil(fields.rawValueDescription)
    }

    func testTextFieldUsesActualValueAsPrimaryText() {
        let snapshot = snapshot(role: "AXTextField", title: "Track name", value: "track name hello")
        let fields = AXSemanticNormalizer().normalize(snapshot)
        XCTAssertEqual(fields.primaryText, "track name hello")
    }

    func testSliderPreservesSemanticNameAndRawValue() {
        let snapshot = snapshot(role: "AXSlider", description: "调制量", help: "调制量", value: "1")
        let fields = AXSemanticNormalizer().normalize(snapshot)
        XCTAssertEqual(fields.kind, .parameter)
        XCTAssertEqual(fields.primaryText, "调制量")
        XCTAssertEqual(fields.rawValueDescription, "1")
        XCTAssertNil(fields.helpText)
    }

    func testParameterPreservesZeroRawValue() {
        let snapshot = snapshot(role: "AXSlider", title: "LFO 相位", value: "0")
        let fields = AXSemanticNormalizer().normalize(snapshot)
        XCTAssertEqual(fields.primaryText, "LFO 相位")
        XCTAssertEqual(fields.rawValueDescription, "0")
    }

    func testAmountValueResolutionRejectsLabelAndFindsPercentage() {
        let resolver = DisplayValueResolver()
        let observations = [
            observation("Amount", CGRect(x: 100, y: 70, width: 70, height: 16), confidence: 0.99),
            observation("100%", CGRect(x: 100, y: 92, width: 45, height: 16), confidence: 0.98)
        ]
        let result = resolver.resolve(observations: observations, controlBounds: CGRect(x: 100, y: 100, width: 40, height: 40), parameterName: "Amount", rawValue: "1")
        XCTAssertEqual(result.value, "100%")
    }

    func testSyncRateAndPhaseValueResolution() {
        let resolver = DisplayValueResolver()
        let rate = resolver.resolve(
            observations: [observation("1/4", CGRect(x: 100, y: 100, width: 30, height: 16), confidence: 0.95)],
            controlBounds: CGRect(x: 100, y: 100, width: 40, height: 40),
            parameterName: "Rate",
            rawValue: "9"
        )
        let phase = resolver.resolve(
            observations: [observation("0.00°", CGRect(x: 100, y: 100, width: 45, height: 16), confidence: 0.95)],
            controlBounds: CGRect(x: 100, y: 100, width: 40, height: 40),
            parameterName: "LFO 相位",
            rawValue: "0"
        )
        XCTAssertEqual(rate.value, "1/4")
        XCTAssertEqual(phase.value, "0.00°")
    }

    func testAmbiguousOCRValuesReturnNoValue() {
        let resolver = DisplayValueResolver()
        let observations = [
            observation("100%", CGRect(x: 100, y: 100, width: 45, height: 16), confidence: 0.80),
            observation("99%", CGRect(x: 100, y: 100, width: 35, height: 16), confidence: 0.80)
        ]
        let result = resolver.resolve(observations: observations, controlBounds: CGRect(x: 100, y: 100, width: 40, height: 40), parameterName: "Amount", rawValue: "1")
        XCTAssertNil(result.value)
    }

    func testParagraphLinesGroupButSidebarLabelsStaySeparate() {
        let builder = OCRBlockBuilder()
        let observations = [
            observation("When the mouse is over a control,", CGRect(x: 100, y: 100, width: 300, height: 16)),
            observation("Info View explains what it does.", CGRect(x: 100, y: 120, width: 280, height: 16)),
            observation("Packs", CGRect(x: 500, y: 100, width: 48, height: 16)),
            observation("Splice", CGRect(x: 500, y: 122, width: 50, height: 16)),
            observation("Cloud", CGRect(x: 500, y: 144, width: 48, height: 16))
        ]
        let blocks = builder.build(from: observations)
        XCTAssertEqual(blocks.count, 4)
        XCTAssertEqual(blocks.first?.text, "When the mouse is over a control,\nInfo View explains what it does.")
    }

    func testCoordinateTransformUsesTopLeftScreenCoordinates() {
        let result = CoordinateSpace.visionToGlobalScreen(CGRect(x: 0.1, y: 0.2, width: 0.4, height: 0.2), captureRegion: CGRect(x: 100, y: 200, width: 600, height: 220))
        XCTAssertEqual(result.origin.x, 160, accuracy: 0.001)
        XCTAssertEqual(result.origin.y, 332, accuracy: 0.001)
        XCTAssertEqual(result.width, 240, accuracy: 0.001)
        XCTAssertEqual(result.height, 44, accuracy: 0.001)
    }

    func testOCRServiceIncludesChineseRecognitionAndLanguageDetection() {
        let service = OCRService()
        XCTAssertTrue(service.recognitionLanguages.contains("zh-Hans"))
        XCTAssertTrue(service.recognitionLanguages.contains("zh-Hant"))
        XCTAssertTrue(service.recognitionLanguages.contains("en-US"))
        XCTAssertTrue(service.recognitionLanguages.contains("fr-FR"))
        XCTAssertTrue(service.automaticallyDetectsLanguage)
        XCTAssertTrue(service.usesLanguageCorrection)
    }

    func testOCRCandidateRankingKeepsHighConfidenceEnglishOverPoorChinese() {
        let ranker = OCRCandidateRanker()
        let candidates = [
            OCRCandidateRankingInput(text: "Frequency", confidence: 0.97),
            OCRCandidateRankingInput(text: "频率?", confidence: 0.38)
        ]
        XCTAssertEqual(ranker.bestIndex(in: candidates, preferHan: true), 0)
    }

    func testOCRCandidateRankingKeepsHighConfidenceChineseOverPoorEnglish() {
        let ranker = OCRCandidateRanker()
        let candidates = [
            OCRCandidateRankingInput(text: "频率", confidence: 0.97),
            OCRCandidateRankingInput(text: "Frequency", confidence: 0.38)
        ]
        XCTAssertEqual(ranker.bestIndex(in: candidates, preferHan: true), 0)
    }

    func testOCRCandidateRankingUsesHanAsNearTieBreaker() {
        let ranker = OCRCandidateRanker()
        let candidates = [
            OCRCandidateRankingInput(text: "Frequency", confidence: 0.92),
            OCRCandidateRankingInput(text: "频率", confidence: 0.90)
        ]
        XCTAssertEqual(ranker.bestIndex(in: candidates, preferHan: true), 1)
    }

    func testOCRCandidateRankingSupportsMixedTextAndEdgeCases() {
        let ranker = OCRCandidateRanker()
        XCTAssertEqual(
            ranker.bestIndex(in: [OCRCandidateRankingInput(text: "滤波器 Frequency", confidence: 0.91)], preferHan: true),
            0
        )
        XCTAssertEqual(
            ranker.bestIndex(in: [OCRCandidateRankingInput(text: "Frequency", confidence: 0.91)], preferHan: true),
            0
        )
        XCTAssertNil(ranker.bestIndex(in: [], preferHan: true))
    }

    func testInfoViewParagraphReconstructionPreservesPunctuationAndOrdering() {
        let builder = OCRBlockBuilder()
        let observations = [
            observation("Attack sets how long it takes", CGRect(x: 100, y: 100, width: 260, height: 16)),
            observation("for the compressor to respond after", CGRect(x: 100, y: 121, width: 280, height: 16)),
            observation("the signal exceeds the threshold.", CGRect(x: 100, y: 142, width: 250, height: 16)),
            observation("Release controls the recovery time.", CGRect(x: 100, y: 210, width: 250, height: 16)),
            observation("Sidebar", CGRect(x: 500, y: 100, width: 48, height: 16))
        ]

        let blocks = builder.build(from: observations)
        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(blocks[0].text, "Attack sets how long it takes\nfor the compressor to respond after\nthe signal exceeds the threshold.")
        XCTAssertEqual(blocks[1].text, "Sidebar")
        XCTAssertEqual(blocks[2].text, "Release controls the recovery time.")
    }

    func testCJKTextJoiningAvoidsWesternSpacesBetweenChineseTokens() {
        XCTAssertEqual(OCRTextJoiner().joined(["调制", "量"]), "调制量")
        XCTAssertEqual(OCRTextJoiner().joined(["你好", "，", "世界"]), "你好，世界")
        XCTAssertEqual(OCRTextJoiner().joined(["（", "调制量", "）"]), "（调制量）")
    }

    func testHanVariantDetectionOnlyTrustsDecisiveCharacters() {
        XCTAssertEqual(HanVariant.detect(in: "简体中文"), "zh-Hans")
        XCTAssertEqual(HanVariant.detect(in: "偏好设置"), "zh-Hans")
        XCTAssertEqual(HanVariant.detect(in: "繁體中文"), "zh-Hant")
        XCTAssertEqual(HanVariant.detect(in: "系統設定"), "zh-Hant")
        // Characters shared by both scripts prove nothing.
        XCTAssertNil(HanVariant.detect(in: "回放"))
        XCTAssertNil(HanVariant.detect(in: "文件"))
        // Mixed scripts are ambiguous too, as is text without Han characters.
        XCTAssertNil(HanVariant.detect(in: "介面与設定"))
        XCTAssertNil(HanVariant.detect(in: "設定フィルター"))
        XCTAssertNil(HanVariant.detect(in: "Envelope"))
    }

    func testHanGlossaryParserSkipsCommentsBlankLinesAndMalformedRows() {
        let text = "# Pandi Han glossary\n音\tsound, tone\n\n量\tmeasure, quantity\nnot a row\n音\tignored duplicate\n好\t\n"
        let parsed = HanGlossaryParser.parse(text)
        XCTAssertEqual(parsed["音"], "sound, tone")
        XCTAssertEqual(parsed["量"], "measure, quantity")
        XCTAssertNil(parsed["好"])
        XCTAssertEqual(parsed.count, 2)
    }

    func testHanGlossaryParserReadsAFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PandiGlossary-\(UUID().uuidString).tsv")
        defer { try? FileManager.default.removeItem(at: url) }
        try "频\tfrequency, rate\n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(HanGlossaryParser.parse(contentsOf: url)["频"], "frequency, rate")
    }

    func testHanGlossaryPublishesReadinessAfterAnAsynchronousOneTimeLoad() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PandiGlossaryLoad-\(UUID().uuidString).tsv")
        defer { try? FileManager.default.removeItem(at: url) }
        try "音\tsound, tone\n量\tmeasure, quantity\n".write(to: url, atomically: true, encoding: .utf8)

        let glossary = HanCharacterGlossary(resourceURL: url)
        XCTAssertFalse(glossary.isReady)
        XCTAssertNil(glossary.gloss(for: "音"), "A first hover must not parse the table synchronously")
        glossary.prepare()
        glossary.prepare()
        try await waitForGlossary(glossary)

        XCTAssertTrue(glossary.isReady)
        XCTAssertEqual(glossary.gloss(for: "音"), "sound, tone")
        XCTAssertEqual(glossary.gloss(for: "量"), "measure, quantity")
    }

    func testBundledHanGlossaryProvidesCharacterMeanings() async throws {
        let glossary = HanCharacterGlossary.shared
        glossary.prepare()
        try await waitForGlossary(glossary)
        XCTAssertEqual(glossary.gloss(for: "音")?.contains("sound"), true)
        XCTAssertEqual(glossary.gloss(for: "量")?.contains("measure"), true)
        XCTAssertEqual(glossary.gloss(for: "率")?.contains("rate"), true)
        // Non-Han input and characters outside the table have no gloss.
        XCTAssertNil(glossary.gloss(for: "A"))
    }

    func testLearningCardRequestIDChangesWithEveryPhase() {
        let response = LearningResponse(
            originalText: "音",
            moduleID: ModuleID("general"),
            detectedLanguage: "zh-Hans",
            pinyin: "yīn",
            characterBreakdown: [],
            glossaryMatches: [],
            translationPlan: nil
        )
        let model = LearningCardModel(phase: .message("Loading…"), moduleLabel: "🐼 General")
        let initial = model.requestID
        model.phase = .result(response)
        let afterResult = model.requestID
        XCTAssertNotEqual(initial, afterResult)
        model.phase = .result(response)
        XCTAssertNotEqual(afterResult, model.requestID, "Re-learning the same text must start a fresh translation request")
    }

    func testTranslationLifecycleRejectsLateAttemptsWithoutCancelingCurrentWatchdog() {
        let firstRequest = UUID()
        var lifecycle = LearningTranslationLifecycle(requestID: firstRequest)
        let firstAttempt = lifecycle.currentOperation
        XCTAssertTrue(lifecycle.startWatchdog(for: firstAttempt))

        lifecycle.retry()
        let retry = lifecycle.currentOperation
        XCTAssertEqual(retry.requestID, firstAttempt.requestID)
        XCTAssertEqual(retry.attempt, firstAttempt.attempt + 1)
        XCTAssertFalse(lifecycle.isCurrent(firstAttempt))
        XCTAssertTrue(lifecycle.startWatchdog(for: retry))
        XCTAssertFalse(lifecycle.finishWatchdog(for: firstAttempt))
        XCTAssertEqual(lifecycle.watchdogOperation, retry)

        let repeatedResult = UUID()
        lifecycle.begin(requestID: repeatedResult)
        let nextResult = lifecycle.currentOperation
        XCTAssertEqual(nextResult.attempt, 0)
        XCTAssertFalse(lifecycle.isCurrent(retry))
        XCTAssertTrue(lifecycle.startWatchdog(for: nextResult))
        XCTAssertFalse(lifecycle.finishWatchdog(for: retry))
        XCTAssertEqual(lifecycle.watchdogOperation, nextResult)
    }

    func testOCRTextJoiningKeepsMixedAbletonLabelsReadable() {
        XCTAssertEqual(OCRTextJoiner().joined(["Filter", "Frequency"]), "Filter Frequency")
        XCTAssertEqual(OCRTextJoiner().joined(["滤波器", "Frequency"]), "滤波器 Frequency")
        XCTAssertEqual(OCRTextJoiner().joined(["OSC", "频率"]), "OSC 频率")
        XCTAssertEqual(OCRTextJoiner().joined(["频率", "440", "Hz"]), "频率 440 Hz")
    }

    func testDisplayValueResolverReconstructsNumberAndUnitTokens() {
        let resolver = DisplayValueResolver()
        let values = [
            ("1.42 kHz", [observation("1.42", CGRect(x: 100, y: 90, width: 32, height: 16)), observation("kHz", CGRect(x: 137, y: 90, width: 28, height: 16))]),
            ("250 Hz", [observation("250", CGRect(x: 100, y: 90, width: 28, height: 16)), observation("Hz", CGRect(x: 132, y: 90, width: 20, height: 16))]),
            ("-6 dB", [observation("-6", CGRect(x: 100, y: 90, width: 20, height: 16)), observation("dB", CGRect(x: 124, y: 90, width: 20, height: 16))]),
            ("30 ms", [observation("30", CGRect(x: 100, y: 90, width: 20, height: 16)), observation("ms", CGRect(x: 124, y: 90, width: 20, height: 16))]),
            ("2.5 s", [observation("2.5", CGRect(x: 100, y: 90, width: 25, height: 16)), observation("s", CGRect(x: 129, y: 90, width: 10, height: 16))]),
            ("120 BPM", [observation("120", CGRect(x: 100, y: 90, width: 25, height: 16)), observation("BPM", CGRect(x: 129, y: 90, width: 30, height: 16))]),
            ("50 %", [observation("50", CGRect(x: 100, y: 90, width: 20, height: 16)), observation("%", CGRect(x: 124, y: 90, width: 10, height: 16))])
        ]

        for (expected, observations) in values {
            let result = resolver.resolve(
                observations: observations,
                controlBounds: CGRect(x: 100, y: 100, width: 40, height: 40),
                parameterName: "Amount",
                rawValue: nil
            )
            XCTAssertEqual(result.value, expected, "Expected reconstructed value \(expected)")
        }
    }

    func testDisplayValueResolverRetainsOCRValueEqualToAXRawValue() {
        let resolver = DisplayValueResolver()
        let result = resolver.resolve(
            observations: [observation("1", CGRect(x: 100, y: 100, width: 12, height: 16))],
            controlBounds: CGRect(x: 100, y: 100, width: 40, height: 40),
            parameterName: "Amount",
            rawValue: "1"
        )
        XCTAssertEqual(result.value, "1")
        XCTAssertTrue(result.candidates.first?.reason.contains("retained") == true)
    }

    func testDisplayValueResolverPrefersVisiblePercentageOverNormalizedAXValue() {
        let resolver = DisplayValueResolver()
        let result = resolver.resolve(
            observations: [
                observation("0.5", CGRect(x: 100, y: 100, width: 24, height: 16), confidence: 0.99),
                observation("50%", CGRect(x: 100, y: 100, width: 34, height: 16), confidence: 0.95)
            ],
            controlBounds: CGRect(x: 100, y: 100, width: 40, height: 40),
            parameterName: "Amount",
            rawValue: "0.5"
        )
        XCTAssertEqual(result.value, "50%")
    }

    func testDisplayValueResolverUsesPositiveUnitAllowList() {
        let resolver = DisplayValueResolver()
        for unit in ["Hz", "kHz", "MHz", "dB", "ms", "s", "sec", "BPM", "%", "st", "semitones", "ct", "cents", "°", "samples", "bars", "beats"] {
            XCTAssertTrue(resolver.isUnitToken(unit), "Expected (unit) to be recognized as a unit")
        }
        for label in ["Mode", "Voices", "Device", "Sync", "Free", "Auto", "Mono", "Stereo", "High", "Low"] {
            XCTAssertFalse(resolver.isUnitToken(label), "Did not expect (label) to be recognized as a unit")
        }

        let falseMeasurement = resolver.resolve(
            observations: [observation("1 Mode", CGRect(x: 100, y: 100, width: 60, height: 16))],
            controlBounds: CGRect(x: 100, y: 100, width: 40, height: 40),
            parameterName: "Voices",
            rawValue: nil
        )
        XCTAssertNil(falseMeasurement.value)
    }

    func testDisplayValueResolverReconstructsSplitMusicalRatiosWithoutMergingNeighbours() {
        let resolver = DisplayValueResolver()
        let control = CGRect(x: 100, y: 100, width: 40, height: 40)
        let expected = ["1/4", "1/8", "1/16", "1/8T", "1/8D", "3/16"]

        for value in expected {
            let parts = value.contains("T") || value.contains("D")
                ? [String(value.dropLast()), String(value.last!)]
                : Array(value.split(separator: "/").flatMap { part in [String(part), "/"] }.dropLast())
            let observations = parts.enumerated().map { index, part in
                observation(part, CGRect(x: 100 + CGFloat(index * 16), y: 100, width: 12, height: 16))
            }
            let result = resolver.resolve(observations: observations, controlBounds: control, parameterName: "Rate", rawValue: "9")
            XCTAssertEqual(result.value, value)
        }

        let unrelated = resolver.resolve(
            observations: [
                observation("1", CGRect(x: 100, y: 100, width: 10, height: 16)),
                observation("4", CGRect(x: 180, y: 100, width: 10, height: 16))
            ],
            controlBounds: control,
            parameterName: "Rate",
            rawValue: "9"
        )
        XCTAssertNotEqual(unrelated.value, "1/4")
    }

    func testTargetReadingOrderRetainsSeveralSelectedLines() {
        let builder = OCRBlockBuilder()
        let observations = [
            observation("Frequency", CGRect(x: 100, y: 100, width: 80, height: 16)),
            observation("1.42", CGRect(x: 190, y: 100, width: 32, height: 16)),
            observation("kHz", CGRect(x: 228, y: 100, width: 28, height: 16)),
            observation("Resonance", CGRect(x: 100, y: 124, width: 82, height: 16)),
            observation("32", CGRect(x: 190, y: 124, width: 20, height: 16)),
            observation("%", CGRect(x: 214, y: 124, width: 10, height: 16))
        ]
        let text = builder.readingOrderText(from: builder.build(from: observations))
        XCTAssertEqual(text, "Frequency 1.42 kHz\nResonance 32 %")
    }

    func testAspectFitTransformAccountsForLetterboxing() {
        let wideInTall = AspectFitTransform(imageSize: CGSize(width: 1000, height: 200), containerSize: CGSize(width: 1000, height: 600))
        XCTAssertEqual(wideInTall.imageFrame, CGRect(x: 0, y: 200, width: 1000, height: 200))
        XCTAssertEqual(wideInTall.rect(forNormalizedCaptureBox: CGRect(x: 0.1, y: 0.25, width: 0.5, height: 0.5)), CGRect(x: 100, y: 250, width: 500, height: 100))

        let portraitInWide = AspectFitTransform(imageSize: CGSize(width: 200, height: 1000), containerSize: CGSize(width: 1000, height: 600))
        XCTAssertEqual(portraitInWide.imageFrame, CGRect(x: 440, y: 0, width: 120, height: 600))
        XCTAssertEqual(portraitInWide.rect(forNormalizedCaptureBox: CGRect(x: 0.25, y: 0.1, width: 0.5, height: 0.2)), CGRect(x: 470, y: 60, width: 60, height: 120))

        let square = AspectFitTransform(imageSize: CGSize(width: 1000, height: 1000), containerSize: CGSize(width: 800, height: 600))
        XCTAssertEqual(square.imageFrame, CGRect(x: 100, y: 0, width: 600, height: 600))
        XCTAssertEqual(square.rect(forNormalizedCaptureBox: CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.5)), CGRect(x: 160, y: 120, width: 300, height: 300))
    }

    func testShortcutRegistrationStatusIsExplicit() {
        XCTAssertEqual(ShortcutRegistrationState.fromRegistrationStatus(noErr), .registered)
        XCTAssertEqual(ShortcutRegistrationState.fromRegistrationStatus(OSStatus(eventHotKeyExistsErr)), .conflict)
        XCTAssertEqual(ShortcutRegistrationState.fromRegistrationStatus(-1234), .failed(-1234))
    }

    func testDefaultShortcutsLeaveScreenshotShortcutsFree() {
        let byCommand = Dictionary(uniqueKeysWithValues: ShortcutDefinition.defaults.map { ($0.command, $0) })
        let commandShift = UInt32(cmdKey | shiftKey)
        XCTAssertEqual(byCommand[.captureText]?.keyCode, UInt32(kVK_ANSI_2))
        XCTAssertEqual(byCommand[.captureText]?.modifiers, commandShift)
        XCTAssertEqual(byCommand[.learnSelection]?.keyCode, UInt32(kVK_ANSI_1))
        XCTAssertEqual(byCommand[.learnSelection]?.modifiers, commandShift)
        XCTAssertEqual(byCommand[.learnUnderCursor]?.keyCode, UInt32(kVK_Space))

        let screenshotKeys: Set<UInt32> = [UInt32(kVK_ANSI_3), UInt32(kVK_ANSI_4), UInt32(kVK_ANSI_5)]
        XCTAssertFalse(ShortcutDefinition.defaults.contains { $0.modifiers == commandShift && screenshotKeys.contains($0.keyCode) })
        XCTAssertEqual(Set(ShortcutDefinition.defaults.map(\.identifier)).count, ShortcutDefinition.defaults.count)
    }

    func testQuartzToAppKitConversionOnSecondaryDisplay() {
        // A display above-right of the main display: Quartz y grows downward,
        // AppKit y grows upward from the bottom of the main display.
        let displayBounds = CGRect(x: 1440, y: -1080, width: 1920, height: 1080)
        let screenFrame = CGRect(x: 1440, y: 900, width: 1920, height: 1080)
        let global = CGRect(x: 1500, y: -1000, width: 200, height: 40)
        let appKit = CoordinateSpace.globalScreenRectToAppKit(global, displayBounds: displayBounds, screenFrame: screenFrame)
        // Top edge sits 80 pt below the display's top (1980), so origin y = 1980 - 80 - 40.
        XCTAssertEqual(appKit, CGRect(x: 1500, y: 1860, width: 200, height: 40))
    }

    func testLearningCardPlacementFitsSmallDisplaysAndDetectsActualMoves() {
        let visible = CGRect(x: 0, y: 0, width: 500, height: 400)
        let anchor = CGRect(x: 450, y: 20, width: 40, height: 20)
        let size = CGSize(width: 250, height: 250)

        XCTAssertEqual(LearningCardPlacement.maximumHeight(in: CGRect(x: 0, y: 0, width: 500, height: 300)), 284)
        XCTAssertEqual(LearningCardPlacement.maximumHeight(in: CGRect(x: 0, y: 0, width: 500, height: 1200)), 640)
        XCTAssertEqual(
            LearningCardPlacement.origin(anchor: anchor, cardSize: size, visibleFrame: visible),
            CGPoint(x: 242, y: 48),
            "The card should move above a low anchor and stay inside the right edge"
        )
        XCTAssertEqual(
            LearningCardPlacement.clampedOrigin(CGPoint(x: -30, y: 500), cardSize: CGSize(width: 200, height: 100), within: visible),
            CGPoint(x: 0, y: 300)
        )
        XCTAssertFalse(LearningCardPlacement.didMove(from: .zero, to: CGPoint(x: 0.5, y: 0.5)))
        XCTAssertTrue(LearningCardPlacement.didMove(from: .zero, to: CGPoint(x: 3, y: 0)))
    }

    func testGlossaryEntryDecodingDefaultsOptionalLists() throws {
        let json = #"[{"id": "attack", "term": "attack", "language": "en"}]"#
        let entries = try JSONDecoder().decode([GlossaryEntry].self, from: Data(json.utf8))
        XCTAssertEqual(entries.first?.translations, [])
        XCTAssertEqual(entries.first?.aliases, [])
        XCTAssertEqual(entries.first?.tags, [])
    }

    func testModuleKnowledgeIncludesBaseModuleChain() throws {
        let fixture = try makeModuleFixtureDirectory()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let glossary = [GlossaryEntry(id: "mana", term: "mana", language: "en", translations: [LocalizedText(language: "zh-Hans", text: "法术力")])]
        try JSONEncoder().encode(glossary).write(to: fixture.package.appendingPathComponent("glossary.json"))
        let manifest = ModuleManifest(
            id: ModuleID("test-domain"),
            name: "Test Domain",
            version: "1.0.0",
            icon: "🧪",
            description: "A fixture module.",
            supportedSourceLanguages: ["en", "zh-Hans"],
            targetLanguage: "zh-Hans",
            baseModuleID: ModuleID("music-production")
        )
        try JSONEncoder().encode(manifest).write(to: fixture.package.appendingPathComponent("manifest.json"))
        let manager = ModuleManager(moduleRoot: fixture.root.appendingPathComponent("Modules"))
        try manager.importModule(from: fixture.package)

        let knowledge = manager.knowledge(for: ModuleID("test-domain"))
        XCTAssertEqual(knowledge.glossary.first?.entry.id, "mana")
        XCTAssertEqual(knowledge.glossary.first?.moduleID, ModuleID("test-domain"))
        XCTAssertTrue(knowledge.glossary.contains { $0.moduleID == ModuleID("music-production") })
    }

    func testTextCapturePostProcessorTrimsEdgesAndPreservesLines() {
        let processor = OCRTextPostProcessor()
        XCTAssertEqual(
            processor.normalize("\n  攻击  \n每当这个生物攻击时\n抽一张牌\n"),
            "攻击\n每当这个生物攻击时\n抽一张牌"
        )
    }

    func testClipboardActionDoesNotWriteEmptyOCR() {
        let clipboard = RecordingClipboard()
        XCTAssertThrowsError(try clipboard.copy(" \n\t")) { error in
            XCTAssertEqual(error as? CaptureError, .clipboardEmpty)
        }
        XCTAssertNil(clipboard.lastText)
    }

    func testClipboardActionPreservesMultilineOCR() throws {
        let clipboard = RecordingClipboard()
        try clipboard.copy("  频率响应\n每当这个生物攻击时  ")
        XCTAssertEqual(clipboard.lastText, "频率响应\n每当这个生物攻击时")
    }

    func testModuleManifestEncodesStableStringID() throws {
        let manifest = ModuleManifest(
            id: ModuleID("music-production"),
            name: "Music Production",
            version: "1.0.0",
            icon: "🎛",
            description: "Production terminology.",
            supportedSourceLanguages: ["en", "zh-Hans"],
            targetLanguage: "zh-Hans"
        )
        let data = try JSONEncoder().encode(manifest)
        let decoded = try JSONDecoder().decode(ModuleManifest.self, from: data)
        XCTAssertEqual(decoded.id, ModuleID("music-production"))
        XCTAssertEqual(decoded.schemaVersion, 1)
    }

    func testModuleManagerProvidesBuiltInsAndGeneralCannotBeDeleted() throws {
        let fixture = try makeModuleFixtureDirectory()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let manager = ModuleManager(moduleRoot: fixture.root.appendingPathComponent("Modules"))

        XCTAssertEqual(manager.modules.map(\.id), [ModuleManager.generalID, ModuleID("music-production")])
        XCTAssertTrue(manager.activeModule.isBuiltIn)
        XCTAssertThrowsError(try manager.delete(ModuleManager.generalID)) { error in
            XCTAssertEqual(error as? ModuleError, .cannotDeleteBuiltIn(ModuleManager.generalID))
        }
    }

    func testModuleManagerImportsDisablesAndDeletesExternalModule() throws {
        let fixture = try makeModuleFixtureDirectory()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let manager = ModuleManager(moduleRoot: fixture.root.appendingPathComponent("Modules"))
        let imported = try manager.importModule(from: fixture.package)

        XCTAssertEqual(imported.id, ModuleID("test-domain"))
        XCTAssertTrue(manager.module(with: imported.id)?.isBuiltIn == false)
        XCTAssertTrue(manager.activate(imported.id))
        XCTAssertTrue(manager.setEnabled(false, for: imported.id))
        XCTAssertEqual(manager.activeModuleID, ModuleManager.generalID)

        XCTAssertThrowsError(try manager.importModule(from: fixture.package)) { error in
            XCTAssertEqual(error as? ModuleError, .duplicateID(imported.id))
        }

        XCTAssertNoThrow(try manager.delete(imported.id))
        XCTAssertNil(manager.module(with: imported.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("Modules/test-domain.pandi-module").path))
    }

    func testModuleValidatorRejectsPathTraversalID() throws {
        let fixture = try makeModuleFixtureDirectory()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let invalidManifest = ModuleManifest(
            id: ModuleID("../escape"),
            name: "Invalid",
            version: "1.0.0",
            icon: "❌",
            description: "Invalid.",
            supportedSourceLanguages: ["en"],
            targetLanguage: "zh-Hans"
        )
        try JSONEncoder().encode(invalidManifest).write(to: fixture.package.appendingPathComponent("manifest.json"))

        XCTAssertThrowsError(try ModulePackageValidator().loadExternalModule(from: fixture.package)) { error in
            XCTAssertEqual(error as? ModuleError, .invalidPackage("module IDs must use lowercase letters, numbers, and hyphens"))
        }
    }

    func testSettingsPersistDiagnosticAndConfirmationPreferences() {
        let suiteName = "PandiTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = PandiSettings(defaults: defaults)
        XCTAssertTrue(settings.showDiagnostics)
        XCTAssertTrue(settings.showTextSniperConfirmation)
        settings.showDiagnostics = false
        settings.debugLogging = true
        settings.showTextSniperConfirmation = false

        let restored = PandiSettings(defaults: defaults)
        XCTAssertFalse(restored.showDiagnostics)
        XCTAssertTrue(restored.debugLogging)
        XCTAssertFalse(restored.showTextSniperConfirmation)
    }

    func testRecordedShortcutsPersistIncludingClearedOnes() {
        let suiteName = "PandiTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = PandiSettings(defaults: defaults)
        XCTAssertEqual(settings.shortcuts[.learnUnderCursor], .optionSpace)
        XCTAssertEqual(settings.shortcuts[.captureWithSpeech]?.modifiers, UInt32(cmdKey | shiftKey | optionKey))
        XCTAssertNil(settings.shortcuts[.readBarcode])

        let barcode = KeyCombo(keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(controlKey | optionKey), key: "B")
        settings.shortcuts[.readBarcode] = barcode
        settings.shortcuts[.learnSelection] = nil
        settings.captureModeKeys[.textToSpeech] = nil

        let restored = PandiSettings(defaults: defaults)
        XCTAssertEqual(restored.shortcuts[.readBarcode], barcode)
        XCTAssertEqual(restored.shortcuts[.readBarcode]?.key, "B")
        XCTAssertNil(restored.shortcuts[.learnSelection], "A cleared shortcut stays cleared")
        XCTAssertEqual(restored.shortcuts[.captureText], PandiCommand.captureText.defaultCombo)
        XCTAssertNil(restored.captureModeKeys[.textToSpeech])
        XCTAssertEqual(restored.captureModeKeys[.keepLineBreaks], CaptureModeOption.keepLineBreaks.defaultCombo)
    }

    func testLegacyLearnUnderCursorChoiceMigrates() {
        let suiteName = "PandiTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("shiftOptionSpace", forKey: "Pandi.settings.learnUnderCursorShortcut")
        XCTAssertEqual(PandiSettings(defaults: defaults).shortcuts[.learnUnderCursor], .shiftOptionSpace)

        defaults.set("hyperSpace", forKey: "Pandi.settings.learnUnderCursorShortcut")
        XCTAssertEqual(PandiSettings(defaults: defaults).shortcuts[.learnUnderCursor], .optionSpace)
    }

    func testShortcutDefinitionsFollowRecordedKeys() {
        var combos: [PandiCommand: KeyCombo] = [:]
        for command in PandiCommand.allCases { combos[command] = command.defaultCombo }
        combos[.learnUnderCursor] = .controlOptionSpace
        let definitions = ShortcutDefinition.definitions(from: combos)
        XCTAssertEqual(definitions.map(\.command), ShortcutDefinition.defaults.map(\.command))
        XCTAssertEqual(definitions.first { $0.command == .learnUnderCursor }?.label, "Control–Option–Space")
        XCTAssertEqual(definitions.first { $0.command == .captureText }?.keyCode, UInt32(kVK_ANSI_2))
        XCTAssertEqual(Set(PandiCommand.allCases.map(\.hotKeyIdentifier)).count, PandiCommand.allCases.count)
        XCTAssertEqual(PandiCommand.learnUnderCursor.hotKeyIdentifier, 1, "Existing identifiers keep their numbers")
        XCTAssertEqual(PandiCommand.captureText.hotKeyIdentifier, 3)
    }

    func testKeyComboDisplayAndReservedKeys() {
        let speech = PandiCommand.captureWithSpeech.defaultCombo!
        XCTAssertEqual(speech.symbols, "⌥⇧⌘2")
        XCTAssertEqual(speech.label, "Option–Shift–Command–2")
        XCTAssertEqual(KeyCombo.optionSpace.symbols, "⌥Space")
        XCTAssertEqual(KeyCombo.optionSpace.menuKeyEquivalent, " ")
        XCTAssertEqual(CaptureModeOption.keepLineBreaks.defaultCombo.menuKeyEquivalent, "l")
        XCTAssertTrue(KeyCombo(keyCode: UInt32(kVK_ANSI_4), modifiers: UInt32(cmdKey | shiftKey), key: "4").isReservedBySystem)
        XCTAssertFalse(speech.isReservedBySystem)
        XCTAssertEqual(
            KeyCombo(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(cmdKey), key: "L"),
            KeyCombo(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(cmdKey), key: "Ł"),
            "Equality ignores the printed key name"
        )
        let globalCombos = PandiCommand.allCases.compactMap(\.defaultCombo)
        XCTAssertTrue(CaptureModeOption.allCases.allSatisfy { !globalCombos.contains($0.defaultCombo) })
    }

    func testJoiningLinesHandlesLatinCJKAndHyphenation() {
        XCTAssertEqual(CapturedTextFormatter.joiningLines("Filter cutoff\nand resonance"), "Filter cutoff and resonance")
        XCTAssertEqual(CapturedTextFormatter.joiningLines("音乐\n制作"), "音乐制作")
        XCTAssertEqual(CapturedTextFormatter.joiningLines("你好。\nHello"), "你好。Hello")
        XCTAssertEqual(CapturedTextFormatter.joiningLines("modu-\nlation depth"), "modulation depth")
        XCTAssertEqual(CapturedTextFormatter.joiningLines("Low-\nPass"), "Low- Pass", "Capitalized continuations keep the hyphen")
        XCTAssertEqual(CapturedTextFormatter.joiningLines("a\n\n  b  "), "a b")
        XCTAssertEqual(CapturedTextFormatter.joiningLines(""), "")
    }

    func testAdditiveClipboardCollectsUntilCleared() {
        var history = AdditiveClipboardHistory()
        XCTAssertEqual(history.append("one"), "one")
        XCTAssertEqual(history.append("two"), "one\ntwo")
        XCTAssertEqual(history.entries.count, 2)
        history.clear()
        XCTAssertEqual(history.append("three"), "three")
    }

    func testLinkDetectionOnlyOpensWholeWebLinks() {
        XCTAssertEqual(LinkDetector.webURL(in: " https://example.com/a?b=1 \n")?.absoluteString, "https://example.com/a?b=1")
        XCTAssertEqual(LinkDetector.webURL(in: "example.com")?.host, "example.com")
        XCTAssertNil(LinkDetector.webURL(in: "See https://example.com for more"))
        XCTAssertNil(LinkDetector.webURL(in: "mailto:someone@example.com"))
        XCTAssertNil(LinkDetector.webURL(in: "Cutoff 440 Hz"))
    }

    func testCustomWordsAndRecognitionLanguageReachOCRConfiguration() {
        let suiteName = "PandiTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(PandiSettings.parseCustomWords("Ableton, Wavetable\nSidechain，混响, Ableton,  "), ["Ableton", "Wavetable", "Sidechain", "混响"])
        let settings = PandiSettings(defaults: defaults)
        XCTAssertEqual(settings.ocrConfiguration.current.recognitionLanguages, OCRLanguageConfiguration.defaultRecognitionLanguages)
        settings.customWords = "Operator, Simpler"
        settings.recognitionLanguage = "zh-Hans"
        settings.detectsLanguageAutomatically = false
        let configuration = settings.ocrConfiguration.current
        XCTAssertEqual(configuration.customWords, ["Operator", "Simpler"])
        XCTAssertEqual(configuration.recognitionLanguages, ["zh-Hans", "en-US", "fr-FR", "zh-Hant"])
        XCTAssertFalse(configuration.automaticallyDetectsLanguage)
        XCTAssertEqual(OCRService(configuration: settings.ocrConfiguration).recognitionLanguages.first, "zh-Hans")
        XCTAssertEqual(PandiSettings(defaults: defaults).ocrConfiguration.current, configuration, "Restored on launch")
    }

    func testSpeechRateMapsWordsPerMinute() {
        XCTAssertEqual(CapturedTextSpeaker.utteranceRate(wordsPerMinute: 180), AVSpeechUtteranceDefaultSpeechRate, accuracy: 0.001)
        XCTAssertLessThan(CapturedTextSpeaker.utteranceRate(wordsPerMinute: 90), AVSpeechUtteranceDefaultSpeechRate)
        XCTAssertLessThanOrEqual(CapturedTextSpeaker.utteranceRate(wordsPerMinute: 450), AVSpeechUtteranceMaximumSpeechRate)
    }

    func testInspectorOpensOnFirstLaunchOrWithoutAccessibility() {
        let suiteName = "PandiTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = PandiSettings(defaults: defaults)
        XCTAssertTrue(settings.showsInspectorAtLaunch(isAccessibilityTrusted: true), "First launch explains permissions")
        settings.hasLaunchedBefore = true

        let relaunched = PandiSettings(defaults: defaults)
        XCTAssertFalse(relaunched.showsInspectorAtLaunch(isAccessibilityTrusted: true), "Later launches start in the menu bar")
        XCTAssertTrue(relaunched.showsInspectorAtLaunch(isAccessibilityTrusted: false), "Shortcuts cannot work without Accessibility")
    }

    private func observation(_ text: String, _ bounds: CGRect, confidence: Float = 0.95) -> OCRTextObservation {
        OCRTextObservation(text: text, confidence: confidence, boundingBox: bounds, normalizedCaptureBox: bounds)
    }

    private func snapshot(
        role: String? = nil,
        title: String? = nil,
        description: String? = nil,
        help: String? = nil,
        value: String? = nil
    ) -> AXElementSnapshot {
        AXElementSnapshot(
            applicationName: "Ableton Live",
            pid: 1,
            role: role,
            subrole: nil,
            title: title,
            elementDescription: description,
            help: help,
            value: value,
            identifier: nil,
            roleDescription: nil,
            position: CGPoint(x: 100, y: 100),
            size: CGSize(width: 40, height: 40),
            enabled: true,
            focused: false,
            selected: false,
            rawAttributes: [:],
            hierarchy: []
        )
    }

    private func makeModuleFixtureDirectory() throws -> (root: URL, package: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PandiTests-\(UUID().uuidString)", isDirectory: true)
        let package = root.appendingPathComponent("Test Domain.pandi-module", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let manifest = ModuleManifest(
            id: ModuleID("test-domain"),
            name: "Test Domain",
            version: "1.0.0",
            icon: "🧪",
            description: "A fixture module.",
            supportedSourceLanguages: ["en", "zh-Hans"],
            targetLanguage: "zh-Hans"
        )
        try JSONEncoder().encode(manifest).write(to: package.appendingPathComponent("manifest.json"))
        try "Fixture context".write(to: package.appendingPathComponent("context.md"), atomically: true, encoding: .utf8)
        return (root, package)
    }

    private func waitForGlossary(_ glossary: HanCharacterGlossary) async throws {
        for _ in 0..<200 {
            if glossary.isReady { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The glossary did not publish readiness after parsing its resource")
    }

    private final class RecordingClipboard: ClipboardProviding {
        var lastText: String?

        func copy(_ text: String) throws {
            let normalized = OCRTextPostProcessor().normalize(text)
            guard !normalized.isEmpty else { throw CaptureError.clipboardEmpty }
            lastText = normalized
        }

        func text() -> String? { lastText }
    }
}
