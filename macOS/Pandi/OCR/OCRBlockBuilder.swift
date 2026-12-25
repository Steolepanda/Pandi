import CoreGraphics
import PandiCore

struct OCRTextJoiner {
    private let punctuationWithoutLeadingSpace: Set<Character> = [
        ".", ",", ";", ":", "!", "?", ")", "]", "}",
        "，", "。", "！", "？", "：", "；", "、", "）", "】", "》", "」", "』"
    ]
    private let punctuationWithoutTrailingSpace: Set<Character> = [
        "(", "[", "{", "（", "【", "《", "「", "『"
    ]

    func joined(_ rawTokens: [String]) -> String {
        rawTokens.reduce(into: "") { result, rawToken in
            let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { return }
            guard !result.isEmpty else {
                result = token
                return
            }
            result += shouldInsertSpace(between: result, and: token) ? " " + token : token
        }
    }

    private func shouldInsertSpace(between left: String, and right: String) -> Bool {
        guard let leftCharacter = left.last, let rightCharacter = right.first else { return false }
        if punctuationWithoutLeadingSpace.contains(rightCharacter) ||
            punctuationWithoutTrailingSpace.contains(leftCharacter) {
            return false
        }
        if leftCharacter == "/" || rightCharacter == "/" { return false }

        // CJK typography does not use spaces between adjacent ideographic
        // tokens. Mixed CJK/Latin and numeric text keeps readable separators.
        if containsCJK(left), containsCJK(right),
           !punctuationWithoutLeadingSpace.contains(rightCharacter),
           !punctuationWithoutTrailingSpace.contains(leftCharacter) {
            return false
        }
        return true
    }

    private func containsCJK(_ text: String) -> Bool {
        HanText.containsCJK(text)
    }
}

/// Turns Vision observations into stable visual lines and paragraph-like blocks.
///
/// Vision can return one observation per line, one per word, or a mixture of
/// both. Building lines first prevents a word in a neighbouring column from
/// being treated as the continuation of a paragraph merely because it shares
/// the same y-coordinate.
struct OCRBlockBuilder {
    var maximumLineGap: CGFloat = 22
    var maximumParagraphGap: CGFloat = 42
    var maximumHorizontalGap: CGFloat = 84
    var minimumLongLineWidth: CGFloat = 120

    func build(from observations: [OCRTextObservation]) -> [OCRTextBlock] {
        let lines = makeLines(from: observations)
        guard !lines.isEmpty else { return [] }

        var blockLines: [[[OCRTextObservation]]] = []
        for line in lines {
            let candidates = blockLines.indices.compactMap { index -> (index: Int, score: CGFloat)? in
                guard let previousLine = blockLines[index].last,
                      shouldJoinParagraph(previousLine: previousLine, currentLine: line, block: blockLines[index]),
                      let previousBounds = bounds(of: previousLine),
                      let currentBounds = bounds(of: line) else { return nil }
                return (index, abs(currentBounds.minY - previousBounds.maxY))
            }
            if let best = candidates.min(by: { $0.score < $1.score }) {
                blockLines[best.index].append(line)
            } else {
                blockLines.append([line])
            }
        }

        return blockLines
            .sorted { lhs, rhs in
                guard let left = lhs.first.flatMap(bounds(of:)), let right = rhs.first.flatMap(bounds(of:)) else { return false }
                if abs(left.minY - right.minY) > 3 { return left.minY < right.minY }
                return left.minX < right.minX
            }
            .map { lineGroups in
            let observations = lineGroups.flatMap { $0 }
            let sorted = observations.sorted(by: readingOrder)
            let bounds = sorted.dropFirst().reduce(sorted[0].boundingBox) { $0.union($1.boundingBox) }
            let confidence = sorted.map(\.confidence).reduce(0, +) / Float(sorted.count)
            let longLineCount = lineGroups.filter(isProseLine).count
            let coherence = min(1, Float(longLineCount) / Float(max(lineGroups.count, 1)))
            return OCRTextBlock(
                observations: sorted,
                text: lineGroups.map(textForLine).joined(separator: "\n"),
                bounds: bounds,
                confidence: confidence,
                coherence: coherence
            )
        }
    }

    /// Reading order for a manual selection. Blocks remain separate when the
    /// geometry suggests paragraph separation, while short labels selected by
    /// the user are intentionally retained rather than semantically filtered.
    func readingOrderText(from blocks: [OCRTextBlock]) -> String {
        blocks
            .sorted {
                if abs($0.bounds.minY - $1.bounds.minY) > 3 { return $0.bounds.minY < $1.bounds.minY }
                return $0.bounds.minX < $1.bounds.minX
            }
            .map(\.text)
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    private func makeLines(from observations: [OCRTextObservation]) -> [[OCRTextObservation]] {
        let ordered = observations.sorted {
            if abs($0.boundingBox.midY - $1.boundingBox.midY) > 2 {
                return $0.boundingBox.midY < $1.boundingBox.midY
            }
            return $0.boundingBox.minX < $1.boundingBox.minX
        }

        var lines: [[OCRTextObservation]] = []
        for observation in ordered {
            let candidates = lines.indices.compactMap { index -> (index: Int, score: CGFloat)? in
                guard let last = lines[index].last else { return nil }
                let centerGap = abs(observation.boundingBox.midY - last.boundingBox.midY)
                let tolerance = max(4, min(observation.boundingBox.height, last.boundingBox.height) * 0.70)
                guard centerGap <= tolerance else { return nil }

                let horizontalGap = max(0, observation.boundingBox.minX - last.boundingBox.maxX)
                let overlaps = observation.boundingBox.intersects(last.boundingBox)
                guard overlaps || horizontalGap <= maximumHorizontalGap else { return nil }
                return (index, centerGap + horizontalGap * 0.02)
            }

            if let best = candidates.min(by: { $0.score < $1.score }) {
                lines[best.index].append(observation)
            } else {
                lines.append([observation])
            }
        }

        return lines
            .map { $0.sorted(by: readingOrder) }
            .sorted {
                if abs($0[0].boundingBox.minY - $1[0].boundingBox.minY) > 2 {
                    return $0[0].boundingBox.minY < $1[0].boundingBox.minY
                }
                return $0[0].boundingBox.minX < $1[0].boundingBox.minX
            }
    }

    private func shouldJoinParagraph(
        previousLine: [OCRTextObservation],
        currentLine: [OCRTextObservation],
        block: [[OCRTextObservation]]
    ) -> Bool {
        guard let previousBounds = bounds(of: previousLine),
              let currentBounds = bounds(of: currentLine) else { return false }

        let verticalGap = currentBounds.minY - previousBounds.maxY
        guard verticalGap >= -4, verticalGap <= maximumParagraphGap else { return false }

        let horizontalOverlap = previousBounds.intersection(currentBounds).width
        let overlapRatio = horizontalOverlap / max(1, min(previousBounds.width, currentBounds.width))
        let aligned = abs(previousBounds.minX - currentBounds.minX) <= 32 || overlapRatio >= 0.18
        guard aligned else { return false }

        // Short stacked UI labels are separate blocks. Prose lines have enough
        // width or words to make paragraph grouping useful and observable.
        return isProseLine(previousLine) || isProseLine(currentLine) || block.contains(where: isProseLine)
    }

    private func isProseLine(_ line: [OCRTextObservation]) -> Bool {
        guard let bounds = bounds(of: line) else { return false }
        let text = textForLine(line)
        return bounds.width >= minimumLongLineWidth || text.count >= 12 || text.split(separator: " ").count >= 3
    }

    private func bounds(of observations: [OCRTextObservation]) -> CGRect? {
        guard let first = observations.first else { return nil }
        return observations.dropFirst().reduce(first.boundingBox) { $0.union($1.boundingBox) }
    }

    private func textForLine(_ line: [OCRTextObservation]) -> String {
        OCRTextJoiner().joined(line.sorted(by: readingOrder).map(\.text))
    }

    private func readingOrder(_ lhs: OCRTextObservation, _ rhs: OCRTextObservation) -> Bool {
        if abs(lhs.boundingBox.midY - rhs.boundingBox.midY) > 2 {
            return lhs.boundingBox.midY < rhs.boundingBox.midY
        }
        return lhs.boundingBox.minX < rhs.boundingBox.minX
    }
}
