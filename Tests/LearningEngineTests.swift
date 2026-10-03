import XCTest
@testable import Pandi

final class LearningEngineTests: XCTestCase {
    private let engine = LocalLearningEngine(nativeLanguage: "en")

    func testPinyinUsesToneMarksAndKeepsLatinText() {
        let transliterator = PinyinTransliterator()
        XCTAssertEqual(transliterator.pinyin(for: "调制量"), "diào zhì liàng")
        XCTAssertEqual(transliterator.pinyin(for: "LFO 相位"), "LFO xiāng wèi")
        XCTAssertNil(transliterator.pinyin(for: "Filter Cutoff"))
    }

    func testCharacterBreakdownIsUniqueAndOrdered() {
        let readings = PinyinTransliterator().breakdown(for: "音量 音高")
        XCTAssertEqual(readings.map(\.character), ["音", "量", "高"])
        XCTAssertEqual(readings.first?.pinyin, "yīn")
    }

    func testLanguageDetectionHandlesChineseEnglishAndFrench() {
        let detector = LanguageDetector()
        let supported = ["en", "zh-Hans", "zh-Hant", "fr"]
        XCTAssertEqual(detector.dominantLanguage(of: "每当这个生物攻击时", constrainedTo: supported), "zh-Hans")
        XCTAssertEqual(detector.dominantLanguage(of: "The attack time of the envelope", constrainedTo: supported), "en")
        XCTAssertEqual(detector.dominantLanguage(of: "Filtre passe-bas", constrainedTo: supported), "fr")
        XCTAssertNil(detector.dominantLanguage(of: "1.42 -6", constrainedTo: supported))
    }

    func testSharedHanLabelsResolveToTheDeclaredChineseVariant() {
        let detector = LanguageDetector()
        let supported = ["en", "zh-Hans", "zh-Hant", "fr"]
        // NaturalLanguage guesses Traditional for characters that are identical
        // in both scripts, so these labels must not become zh-Hant.
        XCTAssertEqual(detector.dominantLanguage(of: "回放", constrainedTo: supported), "zh-Hans")
        XCTAssertEqual(detector.dominantLanguage(of: "文件", constrainedTo: supported), "zh-Hans")
        // A module that declares Traditional Chinese keeps its own variant.
        XCTAssertEqual(detector.dominantLanguage(of: "回放", constrainedTo: ["en", "zh-Hant"]), "zh-Hant")
        // A variant-agnostic "zh" declaration accepts the decisive script.
        XCTAssertEqual(detector.dominantLanguage(of: "学习", constrainedTo: ["en", "zh"]), "zh-Hans")
        XCTAssertEqual(detector.dominantLanguage(of: "學習", constrainedTo: ["en", "zh"]), "zh-Hant")
    }

    func testDecisiveHanCharactersWinOverTheRecognizerGuess() {
        let detector = LanguageDetector()
        let supported = ["en", "zh-Hans", "zh-Hant", "fr"]
        XCTAssertEqual(detector.dominantLanguage(of: "简体中文", constrainedTo: supported), "zh-Hans")
        XCTAssertEqual(detector.dominantLanguage(of: "偏好设置", constrainedTo: supported), "zh-Hans")
        XCTAssertEqual(detector.dominantLanguage(of: "繁體中文", constrainedTo: supported), "zh-Hant")
        XCTAssertEqual(detector.dominantLanguage(of: "系統設定", constrainedTo: supported), "zh-Hant")
        // Japanese is never folded into Chinese.
        XCTAssertEqual(detector.dominantLanguage(of: "設定フィルター"), "ja")
    }

    func testSimplifiedLiveLabelsStayInSimplifiedChineseWhenTranslating() {
        // Regression: "回放" was planned as Traditional Chinese, so macOS
        // offered to download the Traditional on-device translation model.
        let supported = ["en", "zh-Hans", "zh-Hant", "fr"]
        let detected = LanguageDetector().dominantLanguage(of: "回放", constrainedTo: supported)
        XCTAssertEqual(detected, "zh-Hans")
        XCTAssertEqual(
            engine.translationPlan(for: "回放", detected: detected, targetLanguage: "zh-Hans"),
            TranslationPlan(text: "回放", sourceLanguage: "zh-Hans", targetLanguage: "en")
        )
    }

    func testGlossaryMatchesAreOrderedPreferLongerTermsAndRespectWordBoundaries() {
        let glossary = scoped(BuiltInGlossaries.musicProduction)
        let matcher = GlossaryMatcher()

        let english = matcher.matches(in: "Filter Cutoff and Resonance", glossary: glossary)
        XCTAssertEqual(english.map(\.entry.id), ["filter", "cutoff", "resonance"])

        let longer = matcher.matches(in: "Low Cut at 120 Hz", glossary: glossary)
        XCTAssertEqual(longer.first?.entry.id, "low-cut")

        XCTAssertTrue(matcher.matches(in: "Pantheon", glossary: glossary).isEmpty, "\"Pan\" must not match inside a word")
    }

    func testGlossaryMatchesChineseUIText() {
        let matches = GlossaryMatcher().matches(in: "起音时间与释放", glossary: scoped(BuiltInGlossaries.musicProduction))
        XCTAssertEqual(matches.map(\.entry.id), ["attack", "release"])
        XCTAssertEqual(matches.first?.matchedText, "起音")
    }

    func testTranslationDirectionFollowsModuleTargetLanguage() {
        let toChinese = engine.translationPlan(for: "Attack", detected: "en", targetLanguage: "zh-Hans")
        XCTAssertEqual(toChinese, TranslationPlan(text: "Attack", sourceLanguage: "en", targetLanguage: "zh-Hans"))

        let toNative = engine.translationPlan(for: "起音", detected: "zh-Hans", targetLanguage: "zh-Hans")
        XCTAssertEqual(toNative, TranslationPlan(text: "起音", sourceLanguage: "zh-Hans", targetLanguage: "en"))

        let chineseSpeaker = LocalLearningEngine(nativeLanguage: "zh-Hans")
        XCTAssertNil(chineseSpeaker.translationPlan(for: "起音", detected: "zh-Hans", targetLanguage: "zh-Hans"))
        XCTAssertNil(engine.translationPlan(for: "1.42 120", detected: nil, targetLanguage: "zh-Hans"))
    }

    @MainActor
    func testEngineUsesActiveModuleAndBaseModuleGlossaries() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PandiLearning-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let suiteName = "PandiLearningTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let modules = ModuleManager(defaults: defaults, moduleRoot: root)

        let knowledge = modules.knowledge(for: ModuleID("music-production"))
        XCTAssertEqual(knowledge.glossary.first?.moduleID, ModuleID("music-production"))
        XCTAssertEqual(knowledge.targetLanguage, "zh-Hans")

        let response = try await engine.process(LearningRequest(text: "LFO 相位", knowledge: knowledge, applicationContext: nil, source: .cursor))
        XCTAssertEqual(response.pinyin, "LFO xiāng wèi")
        XCTAssertEqual(response.glossaryMatches.map(\.entry.id), ["lfo", "phase"])
        XCTAssertEqual(response.characterBreakdown.map(\.character), ["相", "位"])
        XCTAssertEqual(response.translationPlan?.targetLanguage, "en")
    }

    private func scoped(_ entries: [GlossaryEntry]) -> [ScopedGlossaryEntry] {
        entries.map { ScopedGlossaryEntry(moduleID: ModuleID("music-production"), entry: $0) }
    }
}
