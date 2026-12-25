import Foundation

/// Pure range handling for contextual word learning. All public ranges are
/// UTF-16 offsets, matching AX and Vision text ranges.
public enum LearningContextExtractor {
    public static let maximumContextLength = 800
    public static let maximumFocusLength = 120
    public static let maximumFocusWords = 8

    private static let sentenceStops = Set(".!?。！？…;；\n\r".utf16)

    /// Selects the sentence containing `focusRange`. If sentence boundaries
    /// are absent or the sentence is long, keeps a bounded window around the
    /// focus and marks it as incomplete.
    public static func extract(
        from source: String,
        focusRange: NSRange,
        provenance: LearningContextProvenance
    ) -> LearningTextContext? {
        let value = source as NSString
        guard isComposedRange(focusRange, in: source),
              focusRange.length <= maximumFocusLength,
              isEligibleEnglishFocus(value.substring(with: focusRange)) else { return nil }

        let focusEnd = NSMaxRange(focusRange)
        var sentenceStart = 0
        if focusRange.location > 0 {
            for index in stride(from: focusRange.location - 1, through: 0, by: -1) {
                if sentenceStops.contains(value.character(at: index)) {
                    sentenceStart = index + 1
                    break
                }
            }
        }

        var sentenceEnd = value.length
        if focusEnd < value.length {
            for index in focusEnd..<value.length {
                if sentenceStops.contains(value.character(at: index)) {
                    sentenceEnd = index + 1
                    break
                }
            }
        }

        let sentenceLength = sentenceEnd - sentenceStart
        var truncated = sentenceStart == 0 || sentenceEnd == value.length
        if sentenceLength > maximumContextLength {
            let available = maximumContextLength - focusRange.length
            let beforeLength = min(focusRange.location - sentenceStart, available / 2)
            var start = focusRange.location - beforeLength
            var end = min(sentenceEnd, start + maximumContextLength)
            if end < focusEnd {
                end = focusEnd
                start = max(sentenceStart, end - maximumContextLength)
            }
            sentenceStart = start
            sentenceEnd = end
            truncated = true
        }

        let localFocus = NSRange(location: focusRange.location - sentenceStart, length: focusRange.length)
        let text = value.substring(with: NSRange(location: sentenceStart, length: sentenceEnd - sentenceStart))
        return LearningTextContext(text: text, focusRange: localFocus, provenance: provenance, isTruncated: truncated)
    }

    /// Returns the sole short Latin phrase in a mixed OCR sentence. This is
    /// deliberately conservative and is used only when the user dragged the
    /// whole sentence rather than a single highlighted word.
    public static func uniqueEnglishFocus(in text: String) -> NSRange? {
        let expression = try? NSRegularExpression(
            pattern: "(?<![\\p{Latin}])[\\p{Latin}][\\p{Latin}'’\\-]*(?:[ \\t]+[\\p{Latin}][\\p{Latin}'’\\-]*){0,7}(?![\\p{Latin}])"
        )
        let matches = expression?.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) ?? []
        guard matches.count == 1, let range = matches.first?.range,
              isEligibleEnglishFocus((text as NSString).substring(with: range)) else { return nil }
        return range
    }

    public static func isEligibleEnglishFocus(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, (trimmed as NSString).length <= maximumFocusLength else { return false }
        var hasLatinLetter = false
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.letters.contains(scalar) {
                let code = scalar.value
                guard (0x0041...0x024F).contains(code) || (0x1E00...0x1EFF).contains(code) else { return false }
                hasLatinLetter = true
            } else if CharacterSet.decimalDigits.contains(scalar) ||
                        CharacterSet.whitespacesAndNewlines.contains(scalar) ||
                        "-'’.,!?()".unicodeScalars.contains(scalar) {
                continue
            } else {
                return false
            }
        }
        let words = trimmed.split(whereSeparator: { $0.isWhitespace }).count
        return hasLatinLetter && words <= maximumFocusWords
    }

    public static func isComposedRange(_ range: NSRange, in text: String) -> Bool {
        let length = (text as NSString).length
        guard range.location >= 0, range.length > 0,
              range.location <= length, range.length <= length - range.location,
              Range(range, in: text) != nil else { return false }
        return (text as NSString).rangeOfComposedCharacterSequences(for: range) == range
    }

}

public enum ContextualWordPlanner {
    public static func isEligible(context: LearningTextContext, targetLanguage: String) -> Bool {
        LanguageCode.base(targetLanguage) == "zh" &&
            HanText.containsHan(context.text) &&
            !HanText.containsKanaOrHangul(context.text) &&
            LearningContextExtractor.isEligibleEnglishFocus(context.focusText)
    }

    public static func plan(for request: LearningRequest, matcher: GlossaryMatcher = GlossaryMatcher()) -> ContextualWordPlan? {
        guard request.intent == .contextualWord,
              let context = request.context,
              isEligible(context: context, targetLanguage: request.knowledge.targetLanguage) else { return nil }

        let relevant = matcher.matches(in: context.focusText, glossary: request.knowledge.glossary)
        let candidates = relevant.prefix(6).map { match in
            ContextualWordGlossaryCandidate(
                term: String(match.entry.term.prefix(120)),
                language: String(match.entry.language.prefix(32)),
                translations: match.entry.translations.filter {
                    LanguageCode.base($0.language) == LanguageCode.base(request.knowledge.targetLanguage)
                }.prefix(4).map { LocalizedText(language: String($0.language.prefix(32)), text: String($0.text.prefix(120))) },
                definition: String((match.entry.domainDefinition ?? match.entry.definition ?? "").prefix(240)).nilIfEmpty
            )
        }
        let domain = request.knowledge.moduleContext
            .map { String($0.prefix(500)) }
            .joined(separator: "\n")

        return ContextualWordPlan(
            context: context,
            targetLanguage: request.knowledge.targetLanguage,
            glossaryCandidates: Array(candidates),
            moduleContext: String(domain.prefix(600))
        )
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
