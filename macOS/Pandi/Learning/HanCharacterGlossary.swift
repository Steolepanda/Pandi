import Foundation
import Combine
import PandiCore

/// Short, offline English meanings for individual Han characters, shown when
/// the pointer rests on a character chip in the learning card.
///
/// The table is bundled with the app (Unihan `kDefinition`, Unicode License
/// v3), so a lookup never touches the network and never waits on the
/// translation framework. The table is parsed once, off the main actor.
@MainActor
final class HanCharacterGlossary: ObservableObject {
    static let shared = HanCharacterGlossary()
    static let resourceName = "HanCharacterGlosses"
    static let resourceExtension = "tsv"

    @Published private(set) var isReady = false

    private let resourceURL: URL?
    private var definitions: [String: String]?
    private var loadTask: Task<Void, Never>?

    init(bundle: Bundle = .main) {
        self.resourceURL = bundle.url(forResource: Self.resourceName, withExtension: Self.resourceExtension)
    }

    /// Injectable resource URL keeps the one-time loading path testable.
    init(resourceURL: URL?) {
        self.resourceURL = resourceURL
    }

    /// Starts loading the table if it is not ready yet. Safe to call often.
    func prepare() {
        guard !isReady, loadTask == nil else { return }
        guard let resourceURL else {
            definitions = [:]
            isReady = true
            return
        }
        loadTask = Task { [weak self] in
            let parsed = await Task.detached(priority: .utility) {
                HanGlossaryParser.parse(contentsOf: resourceURL)
            }.value
            guard let self else { return }
            self.definitions = parsed
            self.isReady = true
            self.loadTask = nil
        }
    }

    /// The character's gloss, or `nil` while loading and when the table has no
    /// entry. Lookups never parse the resource on the main actor.
    func gloss(for character: String) -> String? {
        guard isReady else { return nil }
        return definitions?[character]
    }
}
