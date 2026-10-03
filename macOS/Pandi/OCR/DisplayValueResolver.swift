import Foundation
import CoreGraphics

struct DisplayValueCandidate: Identifiable {
    let id = UUID()
    let text: String
    let score: Double
    let reason: String
}

struct DisplayValueResolution {
    let value: String?
    let confidence: Float
    let candidates: [DisplayValueCandidate]
}

struct DisplayValueResolver {
    let padding: CGFloat = 32

    private static let recognizedUnitTokens: Set<String> = [
        "hz", "khz", "mhz",
        "db",
        "ms", "s", "sec", "secs", "second", "seconds",
        "bpm",
        "%", "°",
        "st", "semitone", "semitones",
        "ct", "cent", "cents",
        "sample", "samples",
        "bar", "bars", "beat", "beats"
    ]

    func microOCRRegion(for bounds: CGRect) -> CGRect {
        bounds.insetBy(dx: -padding, dy: -padding * 1.5)
    }

    func resolve(
        observations: [OCRTextObservation],
        controlBounds: CGRect,
        parameterName: String?,
        rawValue: String?
    ) -> DisplayValueResolution {
        let nearby = observations.filter { distanceBetween($0.boundingBox, controlBounds) <= 150 }
        let reconstructed = reconstructValueObservations(nearby)
        let candidates = (nearby + reconstructed)
            .compactMap { candidate(for: $0, controlBounds: controlBounds, parameterName: parameterName, rawValue: rawValue) }
            .sorted { $0.score > $1.score }

        guard let best = candidates.first else {
            return DisplayValueResolution(value: nil, confidence: 0, candidates: [])
        }
        if let second = candidates.dropFirst().first, best.score - second.score < 8 {
            return DisplayValueResolution(value: nil, confidence: min(Float(best.score / 100), 0.59), candidates: candidates)
        }
        return DisplayValueResolution(value: best.text, confidence: min(Float(best.score / 100), 0.99), candidates: candidates)
    }

    private func candidate(
        for observation: OCRTextObservation,
        controlBounds: CGRect,
        parameterName: String?,
        rawValue: String?
    ) -> DisplayValueCandidate? {
        let normalizedText = canonicalDisplay(observation.text)
        guard !normalizedText.isEmpty,
              isValueLike(normalizedText),
              !duplicatesParameterName(normalizedText, parameterName: parameterName) else { return nil }

        let distance = distanceBetween(observation.boundingBox, controlBounds)
        var score = 40.0
        score += Double(observation.confidence) * 35
        score += max(0, 25 - Double(distance) * 0.18)
        if observation.boundingBox.intersects(controlBounds.insetBy(dx: -8, dy: -8)) { score += 28 }
        if containsUnit(normalizedText) || isRatio(normalizedText) { score += 12 }
        if normalizedText.range(of: #"[TtDd]$"#, options: .regularExpression) != nil { score += 8 }
        var reason = distance < 12 ? "touching AX bounds" : "near AX bounds"
        if matchesRawValue(normalizedText, rawValue: rawValue) {
            reason += "; matches AX raw value (retained)"
        }
        return DisplayValueCandidate(text: normalizedText, score: score, reason: reason)
    }

    /// Reconstructs only visually adjacent value tokens. Plain neighbouring
    /// numbers are deliberately not joined, which prevents unrelated controls
    /// from becoming a fabricated ratio.
    private func reconstructValueObservations(_ observations: [OCRTextObservation]) -> [OCRTextObservation] {
        let tokens = observations.filter { isValueToken($0.text) }.sorted(by: readingOrder)
        var merged: [OCRTextObservation] = []
        var index = 0
        while index < tokens.count {
            var current = tokens[index]
            var nextIndex = index + 1
            while nextIndex < tokens.count, shouldJoin(current, tokens[nextIndex]) {
                let next = tokens[nextIndex]
                current = OCRTextObservation(
                    text: canonicalDisplay(joinTokens(current.text, next.text)),
                    confidence: min(current.confidence, next.confidence),
                    boundingBox: current.boundingBox.union(next.boundingBox),
                    normalizedCaptureBox: current.normalizedCaptureBox.union(next.normalizedCaptureBox)
                )
                nextIndex += 1
            }
            if nextIndex > index + 1 { merged.append(current) }
            index = nextIndex
        }
        return merged
    }

    private func shouldJoin(_ left: OCRTextObservation, _ right: OCRTextObservation) -> Bool {
        let leftText = compactToken(left.text)
        let rightText = compactToken(right.text)
        let sameLine = abs(left.boundingBox.midY - right.boundingBox.midY) <= max(left.boundingBox.height, right.boundingBox.height) * 0.75
        let gap = right.boundingBox.minX - left.boundingBox.maxX
        guard sameLine, gap >= -2, gap <= max(18, max(left.boundingBox.height, right.boundingBox.height) * 1.8) else { return false }

        if isNumberToken(leftText) && isUnitToken(rightText) { return true }
        if isNumberToken(leftText) && rightText == "/" { return true }
        if (leftText == "/" || leftText.range(of: #"^\d+/$"#, options: .regularExpression) != nil) && isNumberToken(rightText) { return true }
        if (isRatio(leftText) || isNumberToken(leftText)) && ["T", "D"].contains(rightText.uppercased()) { return true }
        return false
    }

    private func isValueLike(_ text: String) -> Bool {
        let compact = compactToken(text)
        return isRatio(compact) || isNumberWithUnit(compact) || isNumberToken(compact)
    }

    private func isNumberWithUnit(_ text: String) -> Bool {
        guard let (number, unit) = numericPrefixAndUnit(text) else { return false }
        return isNumberToken(number) && isUnitToken(unit)
    }

    private func isRatio(_ text: String) -> Bool {
        text.range(of: #"^\d+\s*/\s*\d+(?:[TtDd])?$"#, options: .regularExpression) != nil
    }

    private func isNumberToken(_ text: String) -> Bool {
        text.range(of: #"^[+-]?\d+(?:[\.,]\d+)?$"#, options: .regularExpression) != nil
    }

    private func isValueToken(_ text: String) -> Bool {
        let compact = compactToken(text)
        return isNumberToken(compact) || isRatio(compact) || compact == "/" || isUnitToken(compact) || compact == "T" || compact == "D"
    }

    func isUnitToken(_ text: String) -> Bool {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Self.recognizedUnitTokens.contains(normalized)
    }

    private func containsUnit(_ text: String) -> Bool {
        isNumberWithUnit(compactToken(text))
    }

    private func joinTokens(_ left: String, _ right: String) -> String {
        let left = left.trimmingCharacters(in: .whitespacesAndNewlines)
        let right = right.trimmingCharacters(in: .whitespacesAndNewlines)
        if left.isEmpty { return right }
        if right == "/" || left.hasSuffix("/") || right.first == "/" || ["T", "D"].contains(right.uppercased()) {
            return left + right
        }
        return left + " " + right
    }

    private func canonicalDisplay(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard !normalized.isEmpty else { return "" }
        return normalized.replacingOccurrences(of: " / ", with: "/")
    }

    private func compactToken(_ text: String) -> String {
        canonicalDisplay(text).replacingOccurrences(of: " ", with: "")
    }

    private func duplicatesParameterName(_ text: String, parameterName: String?) -> Bool {
        guard let parameterName else { return false }
        return compactToken(parameterName).caseInsensitiveCompare(compactToken(text)) == .orderedSame
    }

    private func matchesRawValue(_ text: String, rawValue: String?) -> Bool {
        guard let rawValue else { return false }
        let left = compactToken(text)
        let right = compactToken(rawValue)
        return left == right && text.range(of: #"\d"#, options: .regularExpression) != nil
    }

    private func numericPrefixAndUnit(_ text: String) -> (number: String, unit: String)? {
        let compact = compactToken(text)
        guard let numberRange = compact.range(of: #"^[+-]?\d+(?:[\.,]\d+)?"#, options: .regularExpression) else {
            return nil
        }
        let number = String(compact[numberRange])
        let unit = String(compact[numberRange.upperBound...])
        guard !unit.isEmpty else { return nil }
        return (number, unit)
    }

    private func readingOrder(_ lhs: OCRTextObservation, _ rhs: OCRTextObservation) -> Bool {
        if abs(lhs.boundingBox.midY - rhs.boundingBox.midY) > 2 { return lhs.boundingBox.midY < rhs.boundingBox.midY }
        return lhs.boundingBox.minX < rhs.boundingBox.minX
    }

    private func distanceBetween(_ first: CGRect, _ second: CGRect) -> CGFloat {
        if first.intersects(second) { return 0 }
        let dx = max(second.minX - first.maxX, first.minX - second.maxX, 0)
        let dy = max(second.minY - first.maxY, first.minY - second.maxY, 0)
        return hypot(dx, dy)
    }
}
