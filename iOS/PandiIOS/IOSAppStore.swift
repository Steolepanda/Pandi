import Foundation
import PandiCore
import SwiftUI

@MainActor
final class IOSAppStore: ObservableObject {
    @Published private(set) var settings: KeyboardLearningSettings
    @Published private(set) var ledger: VocabularyLedger
    @Published private(set) var modules: [LearningModule]
    @Published var statusMessage: String?

    private let defaults: UserDefaults
    private let fileManager: FileManager
    private let validator = ModulePackageValidator()

    private enum Keys {
        static let settings = "Pandi.iOS.keyboardSettings"
        static let ledger = "Pandi.iOS.vocabularyLedger"
    }

    init(defaults: UserDefaults = .standard, fileManager: FileManager = .default) {
        self.defaults = defaults
        self.fileManager = fileManager
        self.settings = Self.decode(KeyboardLearningSettings.self, key: Keys.settings, from: defaults) ?? .default
        self.ledger = Self.decode(VocabularyLedger.self, key: Keys.ledger, from: defaults) ?? VocabularyLedger()
        self.modules = [BuiltInModules.general, BuiltInModules.musicProduction]
        reloadModules()
        if settings.shareWithKeyboard, let shared = KeyboardSharedStateFile.read(fileManager: fileManager) {
            ledger = ledger.merging(shared.ledger)
        }
    }

    var activeModule: LearningModule {
        modules.first(where: { $0.id.rawValue == settings.activeModuleID }) ?? BuiltInModules.general
    }

    var activeKnowledge: ModuleKnowledge {
        ModuleKnowledgeBuilder.build(activeModule: activeModule, modules: modules)
    }

    func updateSettings(_ update: (inout KeyboardLearningSettings) -> Void) {
        update(&settings)
        if modules.contains(where: { $0.id.rawValue == settings.activeModuleID }) == false {
            settings.activeModuleID = BuiltInModules.generalID.rawValue
        }
        persistSettings()
        syncSharedStateIfEnabled()
    }

    func activateModule(_ moduleID: String) {
        guard modules.contains(where: { $0.id.rawValue == moduleID }) else { return }
        updateSettings { $0.activeModuleID = moduleID }
    }

    func record(_ kind: VocabularyEventKind, suggestion: VocabularySuggestion) {
        ledger.record(kind, suggestion: suggestion, moduleID: activeModule.id.rawValue)
        persistLedger()
        syncSharedStateIfEnabled()
    }

    func review(_ item: SavedVocabulary, correctly: Bool) {
        let suggestion = VocabularySuggestion(
            vocabularyID: item.vocabularyID,
            originalText: item.originalText,
            replacement: item.chinese,
            pinyin: item.pinyin,
            meaning: item.meaning,
            contextBefore: "",
            contextAfter: "",
            exampleSentence: "",
            alternatives: item.alternatives,
            confidence: 1,
            source: .generalDictionary,
            replacementRange: UTF16TextRange(location: 0, length: max(1, (item.originalText as NSString).length)),
            documentSnapshot: TypingContextSnapshot(beforeInput: "", afterInput: "", selectedText: item.originalText, documentIdentifier: "review"),
            isSelectedText: true
        )
        ledger.record(correctly ? .recalledCorrectly : .recalledIncorrectly, suggestion: suggestion, moduleID: item.moduleID)
        persistLedger()
        syncSharedStateIfEnabled()
    }

    func importModule(from sourceURL: URL) throws {
        let accessStarted = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessStarted { sourceURL.stopAccessingSecurityScopedResource() } }
        let module = try validator.loadExternalModule(from: sourceURL)
        guard !modules.contains(where: { $0.id == module.id }) else { throw ModuleError.duplicateID(module.id) }
        let root = moduleRoot
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let staging = root.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        let stagedPackage = staging.appendingPathComponent("\(module.id.rawValue).pandi-module", isDirectory: true)
        let destination = root.appendingPathComponent("\(module.id.rawValue).pandi-module", isDirectory: true)
        defer { try? fileManager.removeItem(at: staging) }
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        try fileManager.copyItem(at: sourceURL, to: stagedPackage)
        _ = try validator.loadExternalModule(from: stagedPackage)
        guard !fileManager.fileExists(atPath: destination.path) else { throw ModuleError.duplicateID(module.id) }
        try fileManager.moveItem(at: stagedPackage, to: destination)
        reloadModules()
        statusMessage = "Imported \(module.name)."
    }

    func refreshSharedState() {
        guard settings.shareWithKeyboard, let shared = KeyboardSharedStateFile.read(fileManager: fileManager) else { return }
        ledger = ledger.merging(shared.ledger)
        persistLedger()
    }

    private var moduleRoot: URL {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return support.appendingPathComponent("Pandi/Modules", isDirectory: true)
    }

    private func reloadModules() {
        var loaded = [BuiltInModules.general, BuiltInModules.musicProduction]
        guard let children = try? fileManager.contentsOfDirectory(at: moduleRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            modules = loaded
            return
        }
        for child in children where child.pathExtension == "pandi-module" {
            guard let module = try? validator.loadExternalModule(from: child),
                  !loaded.contains(where: { $0.id == module.id }) else { continue }
            loaded.append(module)
        }
        modules = loaded
        if !modules.contains(where: { $0.id.rawValue == settings.activeModuleID }) {
            settings.activeModuleID = BuiltInModules.generalID.rawValue
            persistSettings()
        }
    }

    private func persistSettings() {
        Self.encode(settings, key: Keys.settings, to: defaults)
    }

    private func persistLedger() {
        Self.encode(ledger, key: Keys.ledger, to: defaults)
    }

    private func syncSharedStateIfEnabled() {
        guard settings.shareWithKeyboard else { return }
        do {
            let existing = KeyboardSharedStateFile.read(fileManager: fileManager)
            let sharedLedger = ledger.merging(existing?.ledger ?? VocabularyLedger())
            ledger = sharedLedger
            persistLedger()
            try KeyboardSharedStateFile.write(
                KeyboardSharedState(settings: settings, ledger: sharedLedger, modules: modules),
                fileManager: fileManager
            )
            statusMessage = "Keyboard sharing is ready after you enable Full Access in iOS Settings."
        } catch {
            statusMessage = "Keyboard sharing could not be prepared: \(error.localizedDescription)"
        }
    }

    private static func decode<T: Decodable>(_ type: T.Type, key: String, from defaults: UserDefaults) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func encode<T: Encodable>(_ value: T, key: String, to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}
