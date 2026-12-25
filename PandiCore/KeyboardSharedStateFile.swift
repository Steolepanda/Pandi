import Foundation

public struct KeyboardSharedState: Codable, Equatable, Sendable {
    public var settings: KeyboardLearningSettings
    public var ledger: VocabularyLedger
    public var modules: [LearningModule]
    public var updatedAt: Date

    public init(settings: KeyboardLearningSettings, ledger: VocabularyLedger, modules: [LearningModule], updatedAt: Date = Date()) {
        self.settings = settings
        self.ledger = ledger
        self.modules = modules
        self.updatedAt = updatedAt
    }
}

/// The keyboard can read this optional file with its App Group entitlement;
/// writing it from the keyboard requires user-granted Full Access. Core typing
/// and dictionary lookup never depend on the file.
public enum KeyboardSharedStateFile {
    public static let appGroupIdentifier = "group.com.pandi.ios"
    private static let fileName = "keyboard-learning-state.json"

    public static func read(fileManager: FileManager = .default) -> KeyboardSharedState? {
        guard let url = fileURL(fileManager: fileManager), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(KeyboardSharedState.self, from: data)
    }

    public static func write(_ state: KeyboardSharedState, fileManager: FileManager = .default) throws {
        guard let url = fileURL(fileManager: fileManager) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "The optional Pandi shared container is unavailable."])
        }
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(state)
        try data.write(to: url, options: .atomic)
    }

    public static func isAvailable(fileManager: FileManager = .default) -> Bool {
        fileURL(fileManager: fileManager) != nil
    }

    private static func fileURL(fileManager: FileManager) -> URL? {
        fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appendingPathComponent(fileName, isDirectory: false)
    }
}
