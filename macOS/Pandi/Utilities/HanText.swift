import Foundation

/// Shared CJK script checks used by OCR ranking, text joining, and learning.
public enum HanText {
    public static func isHan(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        return (0x3400...0x4DBF).contains(value) ||
            (0x4E00...0x9FFF).contains(value) ||
            (0xF900...0xFAFF).contains(value) ||
            (0x20000...0x2FA1F).contains(value)
    }

    /// Han plus Japanese kana and Korean Hangul: scripts that do not use
    /// spaces between adjacent words.
    public static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        return isHan(scalar) ||
            (0x3040...0x30FF).contains(value) ||
            (0xAC00...0xD7AF).contains(value)
    }

    public static func containsHan(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: isHan)
    }

    public static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: isCJK)
    }

    /// Japanese kana or Korean Hangul. Han text mixed with these belongs to a
    /// language that does not distinguish Simplified from Traditional Chinese.
    public static func containsKanaOrHangul(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            let value = scalar.value
            return (0x3040...0x30FF).contains(value) ||
                (0x1100...0x11FF).contains(value) ||
                (0xAC00...0xD7AF).contains(value)
        }
    }
}

/// Simplified/Traditional Chinese detection for captured text.
///
/// Most Han characters are written identically in both scripts, so short UI
/// labels often carry no decisive evidence at all: Live's "回放" is the same in
/// Simplified and Traditional Chinese. Only the characters that actually differ
/// are evidence, which is what the ICU script transforms expose.
public enum HanVariant {
    public static let simplified = "zh-Hans"
    public static let traditional = "zh-Hant"

    /// Rewrites Traditional-only characters ("繁體中文" → "繁体中文").
    private static let toSimplified = StringTransform("Hant-Hans")
    /// Rewrites Simplified-only characters ("收藏夹" → "收藏夾").
    private static let toTraditional = StringTransform("Hans-Hant")

    /// Returns the variant the characters prove, or `nil` when the text is
    /// script-ambiguous or mixes both scripts.
    public static func detect(in text: String) -> String? {
        guard HanText.containsHan(text), !HanText.containsKanaOrHangul(text) else { return nil }
        let hasTraditionalCharacters = text.applyingTransform(toSimplified, reverse: false).map { $0 != text } ?? false
        let hasSimplifiedCharacters = text.applyingTransform(toTraditional, reverse: false).map { $0 != text } ?? false
        switch (hasSimplifiedCharacters, hasTraditionalCharacters) {
        case (true, false): return simplified
        case (false, true): return traditional
        default: return nil
        }
    }

    /// True only when the text contains decisive characters from both Chinese
    /// scripts; nil from `detect` alone also covers characters shared by both.
    public static func hasMixedVariants(in text: String) -> Bool {
        guard HanText.containsHan(text), !HanText.containsKanaOrHangul(text) else { return false }
        let hasTraditionalCharacters = text.applyingTransform(toSimplified, reverse: false).map { $0 != text } ?? false
        let hasSimplifiedCharacters = text.applyingTransform(toTraditional, reverse: false).map { $0 != text } ?? false
        return hasTraditionalCharacters && hasSimplifiedCharacters
    }
}
