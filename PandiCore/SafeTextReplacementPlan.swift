import Foundation

public struct SafeTextReplacementPlan: Equatable, Sendable {
    public let originalText: String
    public let replacement: String
    public let documentIdentifier: String
    public let isSelectedText: Bool
    public let cursorAdjustment: Int
    /// The same movement counted in UTF-16 units. Some hosts interpret
    /// `adjustTextPosition(byCharacterOffset:)` this way instead of by
    /// grapheme, which only differs around emoji and combined characters.
    public let cursorAdjustmentUTF16: Int
    public let deleteCharacterCount: Int
    public let expectedBeforeSuffix: String
    public let expectedAfterPrefix: String

    public init(
        originalText: String,
        replacement: String,
        documentIdentifier: String,
        isSelectedText: Bool,
        cursorAdjustment: Int,
        cursorAdjustmentUTF16: Int? = nil,
        deleteCharacterCount: Int,
        expectedBeforeSuffix: String,
        expectedAfterPrefix: String
    ) {
        self.originalText = originalText
        self.replacement = replacement
        self.documentIdentifier = documentIdentifier
        self.isSelectedText = isSelectedText
        self.cursorAdjustment = cursorAdjustment
        self.cursorAdjustmentUTF16 = cursorAdjustmentUTF16 ?? cursorAdjustment
        self.deleteCharacterCount = deleteCharacterCount
        self.expectedBeforeSuffix = expectedBeforeSuffix
        self.expectedAfterPrefix = expectedAfterPrefix
    }
}

/// Builds and validates a conservative replacement operation using only the
/// exact proxy snapshot that produced a suggestion. UIKit movement and edits
/// are performed by the keyboard extension after this plan is approved.
public enum SafeTextReplacementPlanner {
    public static func makePlan(
        for suggestion: VocabularySuggestion,
        currentSnapshot rawSnapshot: TypingContextSnapshot
    ) -> SafeTextReplacementPlan? {
        let snapshot = TypingContextAnalyzer.boundedSnapshot(rawSnapshot)
        guard snapshot == suggestion.documentSnapshot,
              let documentIdentifier = snapshot.documentIdentifier,
              !documentIdentifier.isEmpty else { return nil }

        let fullText = snapshot.fullContext
        let range = suggestion.replacementRange
        let length = (fullText as NSString).length
        guard range.location >= 0, range.length > 0, range.location <= length,
              range.length <= length - range.location,
              let swiftRange = Range(NSRange(location: range.location, length: range.length), in: fullText),
              String(fullText[swiftRange]) == suggestion.originalText else { return nil }

        if suggestion.isSelectedText {
            guard snapshot.selectedText == suggestion.originalText,
                  range.location == (snapshot.beforeInput as NSString).length else { return nil }
            return SafeTextReplacementPlan(
                originalText: suggestion.originalText,
                replacement: suggestion.replacement,
                documentIdentifier: documentIdentifier,
                isSelectedText: true,
                cursorAdjustment: 0,
                deleteCharacterCount: 0,
                expectedBeforeSuffix: snapshot.beforeInput,
                expectedAfterPrefix: snapshot.afterInput
            )
        }

        guard snapshot.selectedText?.isEmpty != false else { return nil }
        let cursorUTF16 = (snapshot.beforeInput as NSString).length
        guard cursorUTF16 <= length else { return nil }
        let cursorIndex = String.Index(utf16Offset: cursorUTF16, in: fullText)
        let targetEndIndex = swiftRange.upperBound
        let adjustment = fullText.distance(from: cursorIndex, to: targetEndIndex)
        let adjustmentUTF16 = targetEndIndex.utf16Offset(in: fullText) - cursorUTF16
        let beforeTarget = String(fullText[..<targetEndIndex])
        let afterTarget = String(fullText[targetEndIndex...])
        let beforeSuffix = String(beforeTarget.suffix(max(24, suggestion.originalText.count + 8)))
        let afterPrefix = String(afterTarget.prefix(24))

        return SafeTextReplacementPlan(
            originalText: suggestion.originalText,
            replacement: suggestion.replacement,
            documentIdentifier: documentIdentifier,
            isSelectedText: false,
            cursorAdjustment: adjustment,
            cursorAdjustmentUTF16: adjustmentUTF16,
            deleteCharacterCount: suggestion.originalText.count,
            expectedBeforeSuffix: beforeSuffix,
            expectedAfterPrefix: afterPrefix
        )
    }

    public static func validatesCurrentSnapshot(
        _ rawSnapshot: TypingContextSnapshot,
        for plan: SafeTextReplacementPlan
    ) -> Bool {
        let snapshot = TypingContextAnalyzer.boundedSnapshot(rawSnapshot)
        guard snapshot.documentIdentifier == plan.documentIdentifier else { return false }
        if plan.isSelectedText {
            return snapshot.selectedText == plan.originalText
        }
        return snapshot.selectedText?.isEmpty != false
    }

    /// Called after moving the insertion point and before deleting anything.
    public static func validatesMovedCursor(
        _ rawSnapshot: TypingContextSnapshot,
        for plan: SafeTextReplacementPlan
    ) -> Bool {
        let snapshot = TypingContextAnalyzer.boundedSnapshot(rawSnapshot)
        guard !plan.isSelectedText,
              snapshot.documentIdentifier == plan.documentIdentifier,
              snapshot.selectedText?.isEmpty != false,
              snapshot.beforeInput.hasSuffix(plan.expectedBeforeSuffix) else { return false }
        if !plan.expectedAfterPrefix.isEmpty, !snapshot.afterInput.hasPrefix(plan.expectedAfterPrefix) { return false }
        return snapshot.beforeInput.hasSuffix(plan.originalText)
    }
}
