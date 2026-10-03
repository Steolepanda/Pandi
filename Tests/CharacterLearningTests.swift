import XCTest
@testable import Pandi

@MainActor
final class CharacterLearningTests: XCTestCase {
    func testPronunciationAcceptsMandarinAndRejectsCantoneseAndOtherLanguages() {
        XCTAssertEqual(ChinesePronunciation.languagePriority("zh-CN"), 0)
        XCTAssertEqual(ChinesePronunciation.languagePriority("zh_SG"), 1)
        XCTAssertEqual(ChinesePronunciation.languagePriority("zh-TW"), 2)
        XCTAssertNil(ChinesePronunciation.languagePriority("zh-HK"))
        XCTAssertNil(ChinesePronunciation.languagePriority("en-US"))
        XCTAssertNil(ChinesePronunciation.languagePriority("ja-JP"))
    }

    func testStrokeTimelineWritesInOrderWithAPauseAndFinishes() {
        let timeline = HanStrokeTimeline(medians: [[[0, 0], [650, 0]], [[0, 0], [0, 650]]])
        XCTAssertEqual(timeline.progress(at: -1), [0, 0])
        XCTAssertEqual(timeline.progress(at: 0.5), [0.5, 0])
        XCTAssertEqual(timeline.progress(at: 1.1), [1, 0], "The pause must not start the next stroke")
        XCTAssertEqual(timeline.progress(at: 1.68)[1], 0.5, accuracy: 0.0001)
        XCTAssertEqual(timeline.progress(at: timeline.totalDuration), [1, 1])
        XCTAssertEqual(timeline.progress(at: 100), [1, 1])
        let complex = HanStrokeTimeline(medians: Array(repeating: [[0, 0], [487, 283]], count: 19))
        XCTAssertEqual(complex.progress(at: complex.totalDuration), Array(repeating: 1, count: 19))
    }

    func testStrokePathsFlipTheFontCoordinatesAndRejectMalformedData() throws {
        let path = try XCTUnwrap(HanStrokePath.parse("M 10 900 L 20 800 L 30 900 Z"))
        XCTAssertEqual(path.boundingBoxOfPath, CGRect(x: 10, y: 0, width: 20, height: 100))
        XCTAssertNotNil(HanStrokePath.parse("M 0 0 Q 10 10 20 0 C 30 10 40 10 50 0 Z"))
        XCTAssertNil(HanStrokePath.parse("M 0 0 L 10"))
        XCTAssertNil(HanStrokePath.parse("L 10 10"))
        XCTAssertNil(HanStrokePath.parse("M 0 0 A 10 10 0 0 0 20 20"))
        XCTAssertNil(HanStrokePath.parse(""))
    }

    func testBundledStrokesCoverSimplifiedTraditionalAndMusicCharacters() async throws {
        let store = HanStrokeStore.shared
        for character in ["一", "二", "你", "好", "中", "国", "國", "学", "學", "音", "量", "频", "率"] {
            let record = try await store.strokes(for: character)
            let data = try XCTUnwrap(record, "Missing bundled strokes for \(character)")
            XCTAssertEqual(data.character, character)
            XCTAssertTrue(data.isValid)
            XCTAssertNotNil(StrokeDrawing(data: data), "All stroke paths must be renderable for \(character)")
        }
        let two = try await store.strokes(for: "二")
        XCTAssertEqual(two?.strokes.count, 2)
        let unsupported = try await store.strokes(for: "𠀀")
        XCTAssertNil(unsupported)
        let nonHan = try await store.strokes(for: "A")
        XCTAssertNil(nonHan)
    }

    func testMissingStrokeResourcesFailExplicitly() async {
        let store = HanStrokeStore(dataURL: nil, indexURL: nil)
        do {
            _ = try await store.strokes(for: "音")
            XCTFail("Missing resources should show a loading error, not a blank animation")
        } catch { }
    }

    func testStrokeIndexCannotReadOutsideTheResource() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PandiStrokeTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let dataURL = root.appendingPathComponent("data.jsonl")
        let indexURL = root.appendingPathComponent("index.json")
        try Data("{}\n".utf8).write(to: dataURL)
        try Data("{\"音\":[9223372036854775807,10]}".utf8).write(to: indexURL)
        let store = HanStrokeStore(dataURL: dataURL, indexURL: indexURL)
        do {
            _ = try await store.strokes(for: "音")
            XCTFail("An invalid offset must fail without overflow or an out-of-bounds read")
        } catch { }
    }
}
