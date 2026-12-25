import Foundation

/// Parses the bundled `character<TAB>gloss` table. Kept separate from the
/// loader so the parsing rules are unit-testable without the app bundle.
public enum HanGlossaryParser {
    /// Blank lines and `#` comments are ignored. The first gloss for a
    /// character wins; malformed lines are skipped instead of failing the load.
    public static func parse(_ text: String) -> [String: String] {
        var definitions: [String: String] = [:]
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard !line.hasPrefix("#") else { continue }
            let fields = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard fields.count == 2 else { continue }
            let character = String(fields[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            let gloss = String(fields[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard character.count == 1, !gloss.isEmpty, definitions[character] == nil else { continue }
            definitions[character] = gloss
        }
        return definitions
    }

    public static func parse(contentsOf url: URL) -> [String: String] {
        (try? String(contentsOf: url, encoding: .utf8)).map(parse) ?? [:]
    }
}
