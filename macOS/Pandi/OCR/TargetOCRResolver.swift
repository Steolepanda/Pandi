import CoreGraphics

/// Turns a selected-region capture into a normal `CursorContext`.
/// The selection itself is the semantic intent; OCR is responsible only for
/// recognition and reading order, so no AX element guessing happens here.
struct TargetOCRResolver {
    let recognitionLanguages: [String]

    func resolve(capture: TextCaptureResult, selection: CGRect) -> PerceptionResult {
        let region = capture.frame?.region ?? selection
        return PerceptionResult(
            context: makeContext(
                selection: selection,
                region: region,
                applicationName: capture.applicationContext?.applicationName,
                primaryText: capture.hasUsableText ? capture.text : nil,
                confidence: capture.confidence ?? 0
            ),
            snapshot: nil,
            captureFrame: capture.frame,
            observations: capture.observations,
            blocks: capture.blocks,
            valueCandidates: []
        )
    }

    /// Result used when the region could not be captured at all.
    func failure(selection: CGRect, applicationName: String?) -> PerceptionResult {
        PerceptionResult(
            context: makeContext(selection: selection, region: selection, applicationName: applicationName, primaryText: nil, confidence: 0),
            snapshot: nil,
            captureFrame: nil,
            observations: [],
            blocks: [],
            valueCandidates: []
        )
    }

    private func makeContext(
        selection: CGRect,
        region: CGRect,
        applicationName: String?,
        primaryText: String?,
        confidence: Float
    ) -> CursorContext {
        CursorContext(
            application: applicationName ?? "Unknown",
            role: nil,
            subrole: nil,
            primaryText: primaryText,
            displayValue: nil,
            helpText: nil,
            rawValueDescription: nil,
            rawAttributes: [
                "targetSelection": selection.debugDescription,
                "captureRegion": region.debugDescription,
                "recognitionLanguages": recognitionLanguages.joined(separator: ", "),
                "source": ContextSource.targetOCR.rawValue
            ],
            elementBounds: region,
            cursorPosition: CGPoint(x: selection.midX, y: selection.midY),
            primarySource: .targetOCR,
            valueSource: nil,
            confidence: confidence
        )
    }
}
