import AppKit
import CoreGraphics
import Foundation

final class OCRCapturePipeline: Sendable {
    private let capture: ScreenCapturing
    private let ocr: TextRecognizing
    private let blockBuilder: OCRBlockBuilder
    private let postProcessor: OCRTextPostProcessor

    init(
        capture: ScreenCapturing,
        ocr: TextRecognizing,
        blockBuilder: OCRBlockBuilder = OCRBlockBuilder(),
        postProcessor: OCRTextPostProcessor = OCRTextPostProcessor()
    ) {
        self.capture = capture
        self.ocr = ocr
        self.blockBuilder = blockBuilder
        self.postProcessor = postProcessor
    }

    var recognitionLanguages: [String] {
        ocr.recognitionLanguages
    }

    func capture(
        request: CaptureRequest,
        region: CGRect,
        anchor: CGPoint
    ) async throws -> TextCaptureResult {
        guard capture.isPermitted else {
            throw CaptureError.screenRecordingPermissionUnavailable
        }
        guard let frame = await capture.captureExact(region: region, anchor: anchor) else {
            throw CaptureError.captureFailed
        }

        let observations = ocr.recognize(frame: frame)
        let blocks = blockBuilder.build(from: observations)
        let text = postProcessor.text(from: blocks)
        let confidence = confidence(for: observations, blocks: blocks)
        let bounds = blocks.reduce(nil) { partial, block in
            partial.map { $0.union(block.bounds) } ?? block.bounds
        }
        let diagnostics = CaptureDiagnostics(
            region: frame.region,
            observationCount: observations.count,
            blockCount: blocks.count,
            recognitionLanguages: ocr.recognitionLanguages
        )

        return TextCaptureResult(
            text: text,
            confidence: confidence,
            bounds: bounds,
            source: request.source,
            timestamp: Date(),
            applicationContext: request.applicationContext,
            moduleID: request.moduleID,
            diagnostics: diagnostics,
            observations: observations,
            blocks: blocks,
            frame: frame
        )
    }

    private func confidence(for observations: [OCRTextObservation], blocks: [OCRTextBlock]) -> Float? {
        guard !observations.isEmpty, !blocks.isEmpty else { return nil }
        let recognition = observations.map(\.confidence).reduce(0, +) / Float(observations.count)
        let coherence = blocks.map(\.coherence).reduce(0, +) / Float(blocks.count)
        return min(0.99, max(0.15, recognition * 0.75 + coherence * 0.25))
    }
}

/// Coordinates user-driven region selection without knowing whether the
/// result is destined for the clipboard, CursorContext, or learning.
@MainActor
final class CaptureCoordinator {
    let pipeline: OCRCapturePipeline
    private let selectionController: TargetSelectionController
    private let clipboard: ClipboardProviding

    init(
        pipeline: OCRCapturePipeline,
        selectionController: TargetSelectionController? = nil,
        clipboard: ClipboardProviding = ClipboardService()
    ) {
        self.pipeline = pipeline
        self.selectionController = selectionController ?? TargetSelectionController()
        self.clipboard = clipboard
    }

    var isSelecting: Bool {
        selectionController.isActive
    }

    func beginSelection(
        onSelection: @escaping (CGRect) -> Void,
        onCancel: @escaping () -> Void
    ) {
        selectionController.begin(onSelection: onSelection, onCancel: onCancel)
    }

    func cancelSelection() {
        selectionController.cancel()
    }

    func capture(
        request: CaptureRequest,
        region: CGRect
    ) async throws -> TextCaptureResult {
        try await pipeline.capture(
            request: request,
            region: region,
            anchor: CGPoint(x: region.midX, y: region.midY)
        )
    }

    func copy(_ result: TextCaptureResult) throws {
        try clipboard.copy(result.text)
    }
}
