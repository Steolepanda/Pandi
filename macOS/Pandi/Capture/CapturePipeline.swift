import AppKit
import CoreGraphics
import Foundation
import PandiCore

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

        return recognize(frame: frame, request: request)
    }

    /// A learning-only neighboring ROI. The capture service requires a known
    /// owning window and excludes Pandi's own windows before returning pixels.
    func captureContext(
        request: CaptureRequest,
        region: CGRect,
        anchor: CGPoint,
        windowOwnerPID: pid_t?
    ) async throws -> TextCaptureResult {
        guard capture.isPermitted else {
            throw CaptureError.screenRecordingPermissionUnavailable
        }
        guard let frame = await capture.captureContext(region: region, anchor: anchor, windowOwnerPID: windowOwnerPID) else {
            throw CaptureError.captureFailed
        }
        return recognize(frame: frame, request: request)
    }

    private func recognize(frame: CaptureFrame, request: CaptureRequest) -> TextCaptureResult {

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

    func captureFrame(region: CGRect) async throws -> CaptureFrame {
        guard capture.isPermitted else {
            throw CaptureError.screenRecordingPermissionUnavailable
        }
        guard let frame = await capture.captureExact(region: region, anchor: CGPoint(x: region.midX, y: region.midY)) else {
            throw CaptureError.captureFailed
        }
        return frame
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
        modeToggles: [SelectionModeToggle] = [],
        onSelection: @escaping (CGRect) -> Void,
        onCancel: @escaping () -> Void
    ) {
        selectionController.begin(modeToggles: modeToggles, onSelection: onSelection, onCancel: onCancel)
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

    func copy(_ text: String) throws {
        try clipboard.copy(text)
    }

    /// Captures `region` without recognizing text, for barcode reading.
    func captureFrame(region: CGRect) async throws -> CaptureFrame {
        try await pipeline.captureFrame(region: region)
    }

    func captureContext(
        request: CaptureRequest,
        region: CGRect,
        anchor: CGPoint,
        windowOwnerPID: pid_t?
    ) async throws -> TextCaptureResult {
        try await pipeline.captureContext(request: request, region: region, anchor: anchor, windowOwnerPID: windowOwnerPID)
    }
}
