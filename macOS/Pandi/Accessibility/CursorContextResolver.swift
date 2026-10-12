import AppKit
import CoreGraphics

struct PerceptionResult {
    let context: CursorContext
    let snapshot: AXElementSnapshot?
    let captureFrame: CaptureFrame?
    let observations: [OCRTextObservation]
    let blocks: [OCRTextBlock]
    let valueCandidates: [DisplayValueCandidate]
}

/// AX-first perception at the pointer, with bounded OCR fallbacks. All
/// platform access goes through protocols so the decision logic can be tested
/// with recorded snapshots and OCR observations.
final class CursorContextResolver: Sendable {
    private let accessibility: AccessibilityProviding
    private let capture: ScreenCapturing
    private let ocr: TextRecognizing
    private let frontmostApplication: @Sendable () -> ApplicationContext
    private let ownProcessID: pid_t
    private let normalizer = AXSemanticNormalizer()
    private let blockBuilder = OCRBlockBuilder()
    private let selector = CursorTextSelector()
    private let valueResolver = DisplayValueResolver()

    init(
        accessibility: AccessibilityProviding,
        capture: ScreenCapturing,
        ocr: TextRecognizing,
        frontmostApplication: @escaping @Sendable () -> ApplicationContext = { .current },
        ownProcessID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) {
        self.accessibility = accessibility
        self.capture = capture
        self.ocr = ocr
        self.frontmostApplication = frontmostApplication
        self.ownProcessID = ownProcessID
    }

    func resolve(at pointer: CGPoint) async -> PerceptionResult {
        let snapshot = accessibility.snapshot(at: pointer)
        let semantic = snapshot.map(normalizer.normalize)
        // Pandi's own card and inspector are read through Accessibility only.
        // Automatic captures leave Pandi's windows out, so OCR would read
        // whatever is hidden behind them.
        let isOwnInterface = snapshot?.pid == ownProcessID

        if !isOwnInterface, let snapshot, let semantic, semantic.kind == .parameter, let bounds = snapshot.bounds, capture.isPermitted {
            let region = valueResolver.microOCRRegion(for: bounds)
            if let frame = await capture.capture(region: region, anchor: pointer, windowOwnerPID: snapshot.pid) {
                let observations = ocr.recognize(frame: frame)
                let blocks = blockBuilder.build(from: observations)
                let value = valueResolver.resolve(
                    observations: observations,
                    controlBounds: bounds,
                    parameterName: semantic.primaryText,
                    rawValue: semantic.rawValueDescription
                )
                let source: ContextSource = value.value == nil ? .accessibility : .accessibilityPlusOCR
                let confidence = value.value == nil ? 0.78 : min(0.98, 0.78 + value.confidence * 0.20)
                return PerceptionResult(
                    context: makeContext(
                        snapshot: snapshot,
                        semantic: semantic,
                        pointer: pointer,
                        displayValue: value.value,
                        valueSource: value.value == nil ? nil : .visionOCR,
                        primarySource: source,
                        confidence: confidence
                    ),
                    snapshot: snapshot,
                    captureFrame: frame,
                    observations: observations,
                    blocks: blocks,
                    valueCandidates: value.candidates
                )
            }
        }

        if let snapshot, let semantic,
           (semantic.primaryText != nil || (semantic.kind != .group && semantic.helpText != nil)) {
            return PerceptionResult(
                context: makeContext(
                    snapshot: snapshot,
                    semantic: semantic,
                    pointer: pointer,
                    displayValue: nil,
                    valueSource: nil,
                    primarySource: .accessibility,
                    confidence: semantic.primaryText == nil ? 0.65 : 0.92
                ),
                snapshot: snapshot,
                captureFrame: nil,
                observations: [],
                blocks: [],
                valueCandidates: []
            )
        }

        guard capture.isPermitted, !isOwnInterface else {
            return PerceptionResult(
                context: makeContext(
                    snapshot: snapshot,
                    semantic: semantic,
                    pointer: pointer,
                    displayValue: nil,
                    valueSource: nil,
                    primarySource: .accessibility,
                    confidence: 0.25
                ),
                snapshot: snapshot,
                captureFrame: nil,
                observations: [],
                blocks: [],
                valueCandidates: []
            )
        }

        let pid = snapshot?.pid ?? frontmostApplication().processIdentifier
        guard var frame = await capture.capture(around: pointer, windowOwnerPID: pid) else {
            return PerceptionResult(
                context: makeContext(snapshot: snapshot, semantic: semantic, pointer: pointer, displayValue: nil, valueSource: nil, primarySource: .accessibility, confidence: 0.2),
                snapshot: snapshot,
                captureFrame: nil,
                observations: [],
                blocks: [],
                valueCandidates: []
            )
        }

        var observations = ocr.recognize(frame: frame)
        var blocks = blockBuilder.build(from: observations)
        var selection = selector.select(blocks: blocks, pointer: pointer)

        // Info View paragraphs are often cut at the edge of the bounded ROI.
        // Expand once only when the chosen block looks like prose and visibly
        // touches an ROI edge; ordinary cursor OCR remains bounded.
        if let currentSelection = selection, shouldExpand(frame: frame, block: currentSelection.block) {
            let expandedRegion = frame.region.insetBy(dx: -220, dy: -100)
            if let expandedFrame = await capture.capture(region: expandedRegion, anchor: pointer, windowOwnerPID: pid),
               expandedFrame.region.width > frame.region.width || expandedFrame.region.height > frame.region.height {
                let expandedObservations = ocr.recognize(frame: expandedFrame)
                let expandedBlocks = blockBuilder.build(from: expandedObservations)
                let expandedSelection = selector.select(blocks: expandedBlocks, pointer: pointer)
                if expandedSelection != nil {
                    frame = expandedFrame
                    observations = expandedObservations
                    blocks = expandedBlocks
                    selection = expandedSelection
                }
            }
        }

        let hasAXSemantics = semantic?.primaryText != nil || semantic?.helpText != nil
        let context = makeContext(
            snapshot: snapshot,
            semantic: semantic,
            pointer: pointer,
            primaryText: selection?.block.text,
            displayValue: nil,
            valueSource: nil,
            primarySource: hasAXSemantics ? .accessibilityPlusOCR : .visionOCR,
            confidence: selection.map { Float(min(max($0.score / 150, 0.35), 0.95)) } ?? 0.2
        )
        return PerceptionResult(context: context, snapshot: snapshot, captureFrame: frame, observations: observations, blocks: blocks, valueCandidates: [])
    }

    private func shouldExpand(frame: CaptureFrame, block: OCRTextBlock) -> Bool {
        let edge: CGFloat = 10
        let region = frame.region
        let touchesEdge = block.bounds.minX <= region.minX + edge ||
            block.bounds.maxX >= region.maxX - edge ||
            block.bounds.minY <= region.minY + edge ||
            block.bounds.maxY >= region.maxY - edge
        let looksLikeProse = block.coherence >= 0.35 || block.text.count >= 24
        return touchesEdge && looksLikeProse
    }

    private func makeContext(
        snapshot: AXElementSnapshot?,
        semantic: AXSemanticFields?,
        pointer: CGPoint,
        displayValue: String?,
        valueSource: ContextSource?,
        primarySource: ContextSource,
        confidence: Float
    ) -> CursorContext {
        makeContext(
            snapshot: snapshot,
            semantic: semantic,
            pointer: pointer,
            primaryText: semantic?.primaryText,
            displayValue: displayValue,
            valueSource: valueSource,
            primarySource: primarySource,
            confidence: confidence
        )
    }

    private func makeContext(
        snapshot: AXElementSnapshot?,
        semantic: AXSemanticFields?,
        pointer: CGPoint,
        primaryText: String?,
        displayValue: String?,
        valueSource: ContextSource?,
        primarySource: ContextSource,
        confidence: Float
    ) -> CursorContext {
        CursorContext(
            application: snapshot?.applicationName ?? frontmostApplication().applicationName ?? "Unknown",
            role: snapshot?.role,
            subrole: snapshot?.subrole,
            primaryText: primaryText,
            displayValue: displayValue,
            helpText: semantic?.helpText,
            rawValueDescription: semantic?.rawValueDescription,
            rawAttributes: snapshot?.rawAttributes ?? [:],
            elementBounds: snapshot?.bounds,
            cursorPosition: pointer,
            primarySource: primarySource,
            valueSource: valueSource,
            confidence: confidence
        )
    }
}
