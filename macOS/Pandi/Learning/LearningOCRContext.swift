import Foundation
import PandiCore

/// macOS-only OCR reconciliation. The shared learning module keeps the
/// sentence/range logic platform independent; Vision observations stay here.
extension LearningContextExtractor {
    static func contextFromOCR(
        selectedText: String,
        selectionBounds: CGRect,
        blocks: [OCRTextBlock],
        provenance: LearningContextProvenance = .neighboringOCR
    ) -> LearningTextContext? {
        let selected = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selected.isEmpty else { return nil }
        let candidates = blocks.filter { $0.confidence >= 0.45 && $0.bounds.intersects(selectionBounds) }
        guard candidates.count == 1, let block = candidates.first else { return nil }
        let text = block.text
        let value = text as NSString

        let exactRanges = matchingRanges(of: selected, in: text)
        let focus: NSRange
        if exactRanges.count == 1, let exact = exactRanges.first,
           isEligibleEnglishFocus(value.substring(with: exact)) {
            focus = exact
        } else if exactRanges.count <= 1,
                  selected.compare(text.trimmingCharacters(in: .whitespacesAndNewlines), options: [.caseInsensitive]) == .orderedSame,
                  let inferred = uniqueEnglishFocus(in: text) {
            focus = inferred
        } else {
            return nil
        }
        guard value.length > 0 else { return nil }
        return extract(from: text, focusRange: focus, provenance: provenance)
    }

    private static func matchingRanges(of needle: String, in text: String) -> [NSRange] {
        let value = text as NSString
        let searchLength = (needle as NSString).length
        guard searchLength > 0 else { return [] }
        var results: [NSRange] = []
        var cursor = 0
        while cursor <= value.length - searchLength {
            let range = value.range(of: needle, options: [.caseInsensitive], range: NSRange(location: cursor, length: value.length - cursor))
            guard range.location != NSNotFound else { break }
            results.append(range)
            cursor = range.location + 1
        }
        return results
    }
}
