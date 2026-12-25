import CoreGraphics
import Foundation
import Vision
import PandiCore

enum OCRLanguageConfiguration {
    /// Keep English/French available for the common Ableton vocabulary while
    /// retaining both Chinese recognition models for learning-oriented text.
    static let defaultRecognitionLanguages = ["en-US", "fr-FR", "zh-Hans", "zh-Hant"]

    /// The chosen language first, followed by the rest of the default set.
    static func recognitionLanguages(primary: String?) -> [String] {
        guard let primary, !primary.isEmpty else { return defaultRecognitionLanguages }
        return [primary] + defaultRecognitionLanguages.filter { $0 != primary }
    }

    /// Languages this Mac's Vision text recognizer supports, for Settings.
    static func supportedLanguages() -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        if #available(macOS 15.0, *) {
            request.revision = VNRecognizeTextRequestRevision3
        }
        return (try? request.supportedRecognitionLanguages()) ?? defaultRecognitionLanguages
    }
}

/// The user's recognition preferences from Settings.
struct OCRConfiguration: Equatable, Sendable {
    var primaryLanguage: String?
    var automaticallyDetectsLanguage = true
    var customWords: [String] = []

    var recognitionLanguages: [String] {
        OCRLanguageConfiguration.recognitionLanguages(primary: primaryLanguage)
    }
}

/// Settings live on the main actor while recognition runs elsewhere, so the
/// current configuration is shared through a lock.
final class OCRConfigurationStore: @unchecked Sendable {
    private let lock = NSLock()
    private var value: OCRConfiguration

    init(_ value: OCRConfiguration = OCRConfiguration()) {
        self.value = value
    }

    var current: OCRConfiguration {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func update(_ configuration: OCRConfiguration) {
        lock.lock()
        value = configuration
        lock.unlock()
    }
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
    private let configuration: OCRConfigurationStore
    let usesLanguageCorrection: Bool

    init(
        configuration: OCRConfigurationStore = OCRConfigurationStore(),
        usesLanguageCorrection: Bool = true
    ) {
        self.configuration = configuration
        self.usesLanguageCorrection = usesLanguageCorrection
    }

    var recognitionLanguages: [String] {
        configuration.current.recognitionLanguages
    }

    var automaticallyDetectsLanguage: Bool {
        configuration.current.automaticallyDetectsLanguage
    }

    func recognize(frame: CaptureFrame) -> [OCRTextObservation] {
        let configuration = configuration.current
        let recognitionLanguages = configuration.recognitionLanguages
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = usesLanguageCorrection
        request.automaticallyDetectsLanguage = configuration.automaticallyDetectsLanguage
        request.customWords = configuration.customWords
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
            guard let candidate = bestCandidate(for: observation, languages: recognitionLanguages) else { return nil }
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

    private func bestCandidate(for observation: VNRecognizedTextObservation, languages recognitionLanguages: [String]) -> VNRecognizedText? {
        let candidates = observation.topCandidates(5)
        let inputs = candidates.map { OCRCandidateRankingInput(text: $0.string, confidence: $0.confidence) }
        let preferHan = recognitionLanguages.contains(where: { $0.hasPrefix("zh") })
        guard let index = OCRCandidateRanker().bestIndex(in: inputs, preferHan: preferHan) else { return nil }
        return candidates[index]
    }
}

/// Reads QR codes and barcodes in a captured region, on this Mac.
struct BarcodeReader: Sendable {
    /// Payloads in reading order (top to bottom, then left to right), with
    /// duplicates removed: one code is often detected more than once.
    func payloads(in frame: CaptureFrame) -> [String] {
        let request = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: frame.image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            PandiLog.capture.error("Vision barcode detection failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
        let observations = (request.results ?? []).sorted {
            let lhs = $0.boundingBox, rhs = $1.boundingBox
            if abs(lhs.midY - rhs.midY) > 0.05 { return lhs.midY > rhs.midY }
            return lhs.minX < rhs.minX
        }
        var seen: Set<String> = []
        return observations.compactMap { observation in
            guard let payload = observation.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !payload.isEmpty, seen.insert(payload).inserted else { return nil }
            return payload
        }
    }
}
