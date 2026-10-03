import CoreGraphics
import Vision

enum OCRLanguageConfiguration {
    /// Keep English/French available for the common Ableton vocabulary while
    /// retaining both Chinese recognition models for learning-oriented text.
    static let defaultRecognitionLanguages = ["en-US", "fr-FR", "zh-Hans", "zh-Hant"]
}

struct OCRCandidateRankingInput: Equatable {
    let text: String
    let confidence: Float
}

struct OCRCandidateRanker {
    /// Han text is useful as a tie-breaker, but never at the expense of a
    /// clearly stronger Vision candidate. This keeps bilingual recognition
    /// useful without allowing low-confidence Chinese hallucinations to win.
    var hanPreferenceTolerance: Float = 0.08

    func bestIndex(
        in candidates: [OCRCandidateRankingInput],
        preferHan: Bool
    ) -> Int? {
        guard !candidates.isEmpty else { return nil }
        guard let highestIndex = candidates.indices.max(by: {
            candidates[$0].confidence < candidates[$1].confidence
        }) else { return nil }
        guard preferHan else { return highestIndex }

        let highestConfidence = candidates[highestIndex].confidence
        let eligibleHan = candidates.indices.filter { index in
            containsHanCharacters(candidates[index].text) &&
                candidates[index].confidence >= highestConfidence - hanPreferenceTolerance
        }

        return eligibleHan.max {
            candidates[$0].confidence < candidates[$1].confidence
        } ?? highestIndex
    }

    func containsHanCharacters(_ text: String) -> Bool {
        HanText.containsHan(text)
    }
}

protocol TextRecognizing: Sendable {
    var recognitionLanguages: [String] { get }
    func recognize(frame: CaptureFrame) -> [OCRTextObservation]
}

final class OCRService: TextRecognizing {
    let recognitionLanguages: [String]
    let automaticallyDetectsLanguage: Bool
    let usesLanguageCorrection: Bool

    init(
        recognitionLanguages: [String] = OCRLanguageConfiguration.defaultRecognitionLanguages,
        automaticallyDetectsLanguage: Bool = true,
        usesLanguageCorrection: Bool = true
    ) {
        self.recognitionLanguages = recognitionLanguages
        self.automaticallyDetectsLanguage = automaticallyDetectsLanguage
        self.usesLanguageCorrection = usesLanguageCorrection
    }

    func recognize(frame: CaptureFrame) -> [OCRTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = usesLanguageCorrection
        request.automaticallyDetectsLanguage = automaticallyDetectsLanguage
        if #available(macOS 15.0, *) {
            request.revision = VNRecognizeTextRequestRevision3
        }
        let supportedLanguages = (try? request.supportedRecognitionLanguages()) ?? recognitionLanguages
        let requestedLanguages = recognitionLanguages.filter { supportedLanguages.contains($0) }
        request.recognitionLanguages = requestedLanguages.isEmpty ? supportedLanguages : requestedLanguages

        let handler = VNImageRequestHandler(cgImage: frame.image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            PandiLog.capture.error("Vision text recognition failed: \(error.localizedDescription, privacy: .public)")
            return []
        }

        let imageWidth = CGFloat(frame.image.width)
        let imageHeight = CGFloat(frame.image.height)
        return (request.results ?? []).compactMap { observation in
            guard let candidate = bestCandidate(for: observation) else { return nil }
            let normalized = observation.boundingBox
            let screenBox = CoordinateSpace.visionToGlobalScreen(normalized, captureRegion: frame.region)
            let roiBox = CoordinateSpace.globalScreenToCapture(screenBox, captureRegion: frame.region)
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, imageWidth > 0, imageHeight > 0 else { return nil }
            return OCRTextObservation(
                text: text,
                confidence: candidate.confidence,
                boundingBox: screenBox,
                normalizedCaptureBox: roiBox
            )
        }
    }

    private func bestCandidate(for observation: VNRecognizedTextObservation) -> VNRecognizedText? {
        let candidates = observation.topCandidates(5)
        let inputs = candidates.map { OCRCandidateRankingInput(text: $0.string, confidence: $0.confidence) }
        let preferHan = recognitionLanguages.contains(where: { $0.hasPrefix("zh") })
        guard let index = OCRCandidateRanker().bestIndex(in: inputs, preferHan: preferHan) else { return nil }
        return candidates[index]
    }
}
