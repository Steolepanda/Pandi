import XCTest
import CoreGraphics
@testable import Pandi

/// Exercises `CursorContextResolver` and the selected-region pipeline with
/// recorded AX snapshots and OCR observations instead of live screen access.
final class PerceptionFlowTests: XCTestCase {
    private let pointer = CGPoint(x: 500, y: 400)

    func testAXTextIsUsedWithoutScreenCapture() async {
        let fakes = Fakes(snapshot: snapshot(role: "AXButton", title: "Play"))
        let result = await fakes.resolver.resolve(at: pointer)

        XCTAssertEqual(result.context.primaryText, "Play")
        XCTAssertEqual(result.context.primarySource, .accessibility)
        XCTAssertTrue(fakes.capture.requestedRegions.isEmpty)
        XCTAssertEqual(fakes.ocr.callCount, 0)
    }

    func testGenericGroupFallsBackToCursorOCRAndPicksNearestBlock() async {
        let fakes = Fakes(snapshot: snapshot(role: "AXGroup"))
        fakes.ocr.observations = [
            observation("Sets the filter cutoff", CGRect(x: 420, y: 370, width: 160, height: 16)),
            observation("Far label", CGRect(x: 210, y: 190, width: 60, height: 14))
        ]
        let result = await fakes.resolver.resolve(at: pointer)

        XCTAssertEqual(result.context.primaryText, "Sets the filter cutoff")
        XCTAssertEqual(result.context.primarySource, .visionOCR)
        XCTAssertEqual(fakes.capture.requestedRegions.count, 1)
        XCTAssertNotNil(result.captureFrame)
    }

    func testParameterUsesMicroOCRForDisplayValue() async {
        let fakes = Fakes(snapshot: snapshot(role: "AXSlider", description: "Frequency", value: "0.5", bounds: CGRect(x: 100, y: 100, width: 40, height: 40)))
        fakes.ocr.observations = [
            observation("1.42", CGRect(x: 100, y: 90, width: 32, height: 16)),
            observation("kHz", CGRect(x: 137, y: 90, width: 28, height: 16))
        ]
        let result = await fakes.resolver.resolve(at: CGPoint(x: 120, y: 120))

        XCTAssertEqual(result.context.primaryText, "Frequency")
        XCTAssertEqual(result.context.displayValue, "1.42 kHz")
        XCTAssertEqual(result.context.primarySource, .accessibilityPlusOCR)
        XCTAssertEqual(result.context.valueSource, .visionOCR)
        XCTAssertEqual(fakes.capture.requestedRegions, [DisplayValueResolver().microOCRRegion(for: CGRect(x: 100, y: 100, width: 40, height: 40))])
    }

    func testPandisOwnWindowsAreNeverReadThroughOCR() async {
        // The learning card is a SwiftUI panel: pointing at its padding yields
        // a generic group, which would otherwise fall back to cursor OCR.
        let fakes = Fakes(snapshot: snapshot(role: "AXGroup"))
        fakes.ocr.observations = [observation("Hidden behind the card", CGRect(x: 420, y: 370, width: 160, height: 16))]
        let resolver = CursorContextResolver(accessibility: fakes.accessibility, capture: fakes.capture, ocr: fakes.ocr, ownProcessID: 42)
        let result = await resolver.resolve(at: pointer)

        XCTAssertNil(result.context.primaryText)
        XCTAssertTrue(fakes.capture.requestedRegions.isEmpty)
        XCTAssertEqual(fakes.ocr.callCount, 0)

        let ownLabel = Fakes(snapshot: snapshot(role: "AXStaticText", value: "调制"))
        let labelResult = await CursorContextResolver(accessibility: ownLabel.accessibility, capture: ownLabel.capture, ocr: ownLabel.ocr, ownProcessID: 42).resolve(at: pointer)
        XCTAssertEqual(labelResult.context.primaryText, "调制", "Text in Pandi's own card can still be learned through Accessibility")
    }

    func testMissingScreenRecordingReturnsLowConfidenceAXResult() async {
        let fakes = Fakes(snapshot: snapshot(role: "AXGroup"))
        fakes.capture.permitted = false
        let result = await fakes.resolver.resolve(at: pointer)

        XCTAssertNil(result.context.primaryText)
        XCTAssertEqual(result.context.primarySource, .accessibility)
        XCTAssertEqual(result.context.confidence, 0.25)
        XCTAssertTrue(fakes.capture.requestedRegions.isEmpty)
    }

    func testClippedProseExpandsCaptureOnce() async {
        let fakes = Fakes(snapshot: snapshot(role: "AXGroup"))
        // Touches the top edge of the 600 × 220 ROI above the pointer.
        fakes.ocr.observations = [
            observation("This Info View paragraph continues beyond the capture", CGRect(x: 300, y: 181, width: 400, height: 16))
        ]
        let result = await fakes.resolver.resolve(at: pointer)

        XCTAssertEqual(fakes.capture.requestedRegions.count, 2)
        let (first, second) = (fakes.capture.requestedRegions[0], fakes.capture.requestedRegions[1])
        XCTAssertGreaterThan(second.width, first.width)
        XCTAssertEqual(result.captureFrame?.region, second)
    }

    func testCapturePipelineRequiresScreenRecording() async {
        let fakes = Fakes(snapshot: nil)
        fakes.capture.permitted = false
        let pipeline = OCRCapturePipeline(capture: fakes.capture, ocr: fakes.ocr)
        do {
            _ = try await pipeline.capture(request: CaptureRequest(source: .selectedRegion, intent: .clipboard), region: CGRect(x: 0, y: 0, width: 100, height: 40), anchor: .zero)
            XCTFail("Expected a permission error")
        } catch {
            XCTAssertEqual(error as? CaptureError, .screenRecordingPermissionUnavailable)
        }
    }

    func testSelectedRegionBecomesTargetOCRContext() async throws {
        let fakes = Fakes(snapshot: nil)
        fakes.ocr.observations = [
            observation("每当这个生物攻击时", CGRect(x: 110, y: 110, width: 140, height: 18)),
            observation("抽一张牌", CGRect(x: 110, y: 132, width: 70, height: 18))
        ]
        let region = CGRect(x: 100, y: 100, width: 200, height: 60)
        let pipeline = OCRCapturePipeline(capture: fakes.capture, ocr: fakes.ocr)
        let capture = try await pipeline.capture(
            request: CaptureRequest(source: .selectedRegion, intent: .clipboard, applicationContext: ApplicationContext(bundleIdentifier: nil, applicationName: "Forge")),
            region: region,
            anchor: CGPoint(x: region.midX, y: region.midY)
        )
        let result = TargetOCRResolver(recognitionLanguages: ["zh-Hans"]).resolve(capture: capture, selection: region)

        XCTAssertEqual(capture.text, "每当这个生物攻击时\n抽一张牌")
        XCTAssertEqual(result.context.primarySource, .targetOCR)
        XCTAssertEqual(result.context.primaryText, capture.text)
        XCTAssertEqual(result.context.application, "Forge")
        XCTAssertEqual(result.context.cursorPosition, CGPoint(x: region.midX, y: region.midY))
    }

    // MARK: Fixtures

    private func observation(_ text: String, _ bounds: CGRect) -> OCRTextObservation {
        OCRTextObservation(text: text, confidence: 0.95, boundingBox: bounds, normalizedCaptureBox: bounds)
    }

    private func snapshot(
        role: String,
        title: String? = nil,
        description: String? = nil,
        value: String? = nil,
        bounds: CGRect = CGRect(x: 0, y: 0, width: 1000, height: 800)
    ) -> AXElementSnapshot {
        AXElementSnapshot(
            applicationName: "Ableton Live",
            pid: 42,
            role: role,
            subrole: nil,
            title: title,
            elementDescription: description,
            help: nil,
            value: value,
            identifier: nil,
            roleDescription: nil,
            position: bounds.origin,
            size: bounds.size,
            enabled: true,
            focused: false,
            selected: false,
            rawAttributes: [:],
            hierarchy: []
        )
    }
}

private final class Fakes {
    let accessibility: FakeAccessibility
    let capture = FakeCapture()
    let ocr = FakeOCR()

    init(snapshot: AXElementSnapshot?) {
        accessibility = FakeAccessibility(snapshot: snapshot)
    }

    var resolver: CursorContextResolver {
        CursorContextResolver(
            accessibility: accessibility,
            capture: capture,
            ocr: ocr,
            frontmostApplication: { ApplicationContext(bundleIdentifier: "com.ableton.live", applicationName: "Ableton Live", processIdentifier: 42) }
        )
    }
}

private final class FakeAccessibility: AccessibilityProviding, @unchecked Sendable {
    let snapshotToReturn: AXElementSnapshot?

    init(snapshot: AXElementSnapshot?) {
        snapshotToReturn = snapshot
    }

    var isTrusted: Bool { true }
    func requestPermission() -> Bool { true }
    func snapshot(at point: CGPoint) -> AXElementSnapshot? { snapshotToReturn }
}

private final class FakeCapture: ScreenCapturing, @unchecked Sendable {
    var permitted = true
    private(set) var requestedRegions: [CGRect] = []

    var isPermitted: Bool { permitted }
    func requestPermission() -> Bool { permitted }

    func capture(around point: CGPoint, windowOwnerPID: pid_t?) async -> CaptureFrame? {
        let size = ScreenCaptureService.roiSize
        return frame(for: CGRect(x: point.x - size.width / 2, y: point.y - size.height, width: size.width, height: size.height))
    }

    func capture(region: CGRect, anchor: CGPoint, windowOwnerPID: pid_t?) async -> CaptureFrame? {
        frame(for: region)
    }

    func captureContext(region: CGRect, anchor: CGPoint, windowOwnerPID: pid_t?) async -> CaptureFrame? {
        guard windowOwnerPID != nil else { return nil }
        return frame(for: region)
    }

    func captureExact(region: CGRect, anchor: CGPoint) async -> CaptureFrame? {
        frame(for: region)
    }

    private func frame(for region: CGRect) -> CaptureFrame? {
        requestedRegions.append(region)
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let image = context?.makeImage() else { return nil }
        return CaptureFrame(image: image, region: region, displayBounds: CGRect(x: 0, y: 0, width: 3000, height: 2000), ownerWindowBounds: nil)
    }
}

/// Returns the recorded observations that fall inside the captured frame,
/// mimicking Vision seeing only what the ROI contains.
private final class FakeOCR: TextRecognizing, @unchecked Sendable {
    let recognitionLanguages = ["en-US", "zh-Hans"]
    var observations: [OCRTextObservation] = []
    private(set) var callCount = 0

    func recognize(frame: CaptureFrame) -> [OCRTextObservation] {
        callCount += 1
        return observations.filter { frame.region.intersects($0.boundingBox) }
    }
}
