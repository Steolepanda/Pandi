import Combine
import Foundation

enum ModuleError: LocalizedError, Equatable {
    case invalidPackage(String)
    case unsupportedSchema(Int)
    case duplicateID(ModuleID)
    case moduleNotFound(ModuleID)
    case cannotDeleteBuiltIn(ModuleID)
    case invalidManagedPath
    case filesystem(String)

    var errorDescription: String? {
        switch self {
        case let .invalidPackage(message):
            return "Invalid Pandi module: \(message)"
        case let .unsupportedSchema(version):
            return "Unsupported Pandi module schema version \(version)."
        case let .duplicateID(id):
            return "A module with ID \"\(id.rawValue)\" is already installed."
        case let .moduleNotFound(id):
            return "Module \"\(id.rawValue)\" was not found."
        case let .cannotDeleteBuiltIn(id):
            return "Built-in module \"\(id.rawValue)\" cannot be deleted."
        case .invalidManagedPath:
            return "The module path is outside Pandi's managed module directory."
        case let .filesystem(message):
            return message
        }
    }
}

struct ModulePackageValidator {
    static let currentSchemaVersion = 1
    static let manifestFileName = "manifest.json"
    static let glossaryFileName = "glossary.json"
    static let contextFileName = "context.md"

    private let fileManager: FileManager
    private let decoder: JSONDecoder

    init(fileManager: FileManager = .default, decoder: JSONDecoder = JSONDecoder()) {
        self.fileManager = fileManager
        self.decoder = decoder
    }

    func loadExternalModule(from packageURL: URL) throws -> LearningModule {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: packageURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ModuleError.invalidPackage("the package must be a directory")
        }

        let manifestURL = packageURL.appendingPathComponent(Self.manifestFileName)
        guard fileManager.fileExists(atPath: manifestURL.path) else {
            throw ModuleError.invalidPackage("manifest.json is missing")
        }

        let manifest: ModuleManifest
        do {
            manifest = try decoder.decode(ModuleManifest.self, from: Data(contentsOf: manifestURL))
        } catch {
            throw ModuleError.invalidPackage("manifest.json could not be decoded")
        }
        try validate(manifest)

        let glossary = try loadGlossary(from: packageURL, manifest: manifest)
        let context = try loadContext(from: packageURL)
        return LearningModule(
            manifest: manifest,
            glossary: glossary,
            context: context,
            isBuiltIn: false
        )
    }

    func validate(_ manifest: ModuleManifest) throws {
        guard manifest.schemaVersion > 0, manifest.schemaVersion <= Self.currentSchemaVersion else {
            throw ModuleError.unsupportedSchema(manifest.schemaVersion)
        }
        guard isValidID(manifest.id) else {
            throw ModuleError.invalidPackage("module IDs must use lowercase letters, numbers, and hyphens")
        }
        guard !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ModuleError.invalidPackage("name is empty")
        }
        guard !manifest.version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ModuleError.invalidPackage("version is empty")
        }
        guard !manifest.targetLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ModuleError.invalidPackage("targetLanguage is empty")
        }
    }

    func isValidID(_ id: ModuleID) -> Bool {
        let pattern = "^[a-z0-9]+(?:-[a-z0-9]+)*$"
        return id.rawValue.range(of: pattern, options: .regularExpression) != nil
    }

    private func loadGlossary(from packageURL: URL, manifest: ModuleManifest) throws -> [GlossaryEntry] {
        let glossaryURL = packageURL.appendingPathComponent(Self.glossaryFileName)
        guard fileManager.fileExists(atPath: glossaryURL.path) else { return [] }
        do {
            return try decoder.decode([GlossaryEntry].self, from: Data(contentsOf: glossaryURL))
        } catch {
            throw ModuleError.invalidPackage("glossary.json could not be decoded for \(manifest.id.rawValue)")
        }
    }

    private func loadContext(from packageURL: URL) throws -> ModuleContext? {
        let contextURL = packageURL.appendingPathComponent(Self.contextFileName)
        guard fileManager.fileExists(atPath: contextURL.path) else { return nil }
        do {
            return ModuleContext(text: try String(contentsOf: contextURL, encoding: .utf8))
        } catch {
            throw ModuleError.invalidPackage("context.md could not be read")
        }
    }
}

@MainActor
final class ModuleManager: ObservableObject {
    static let generalID = ModuleID("general")

    @Published private(set) var modules: [LearningModule] = []
    @Published private(set) var activeModuleID = ModuleManager.generalID
    @Published private(set) var validationMessages: [String] = []

    private let fileManager: FileManager
    private let defaults: UserDefaults
    private let validator: ModulePackageValidator
    let moduleRoot: URL

    private enum Keys {
        static let activeModuleID = "Pandi.activeModuleID"
        static let enabledPrefix = "Pandi.module.enabled."
    }

    init(
        fileManager: FileManager = .default,
        defaults: UserDefaults = .standard,
        moduleRoot: URL? = nil
    ) {
        self.fileManager = fileManager
        self.defaults = defaults
        self.validator = ModulePackageValidator(fileManager: fileManager)
        self.moduleRoot = moduleRoot ?? Self.defaultModuleRoot(fileManager: fileManager)
        reload()
    }

    var activeModule: LearningModule {
        module(with: activeModuleID) ?? generalModule
    }

    var enabledModules: [LearningModule] {
        modules.filter { $0.isEnabled }
    }

    @discardableResult
    func activate(_ id: ModuleID) -> Bool {
        guard let module = module(with: id), module.isEnabled else { return false }
        activeModuleID = id
        defaults.set(id.rawValue, forKey: Keys.activeModuleID)
        return true
    }

    @discardableResult
    func setEnabled(_ enabled: Bool, for id: ModuleID) -> Bool {
        guard let index = modules.firstIndex(where: { $0.id == id }) else { return false }
        if id == Self.generalID {
            modules[index].isEnabled = true
            return true
        }

        modules[index].isEnabled = enabled
        defaults.set(enabled, forKey: enabledKey(for: id))
        if !enabled, activeModuleID == id {
            _ = activate(Self.generalID)
        }
        return true
    }

    func module(with id: ModuleID) -> LearningModule? {
        modules.first(where: { $0.id == id })
    }

    /// Snapshot of the module and its base-module chain for the learning
    /// engine. Cycles in `baseModuleID` are ignored.
    func knowledge(for id: ModuleID) -> ModuleKnowledge {
        let root = module(with: id) ?? generalModule
        var chain: [LearningModule] = []
        var visited = Set<ModuleID>()
        var cursor: LearningModule? = root
        while let current = cursor, visited.insert(current.id).inserted {
            chain.append(current)
            cursor = current.baseModuleID.flatMap { module(with: $0) }
        }
        return ModuleKnowledge(
            moduleID: root.id,
            moduleName: root.name,
            targetLanguage: root.manifest.targetLanguage,
            supportedSourceLanguages: root.manifest.supportedSourceLanguages,
            glossary: chain.flatMap { module in
                module.glossary.map { ScopedGlossaryEntry(moduleID: module.id, entry: $0) }
            }
        )
    }

    @discardableResult
    func importModule(from sourceURL: URL) throws -> LearningModule {
        let source = sourceURL.standardizedFileURL
        let sourceModule = try validator.loadExternalModule(from: source)
        guard module(with: sourceModule.id) == nil else {
            throw ModuleError.duplicateID(sourceModule.id)
        }
        try ensureModuleRoot()

        let stagingURL = moduleRoot.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        let stagedPackageURL = stagingURL.appendingPathComponent("\(sourceModule.id.rawValue).pandi-module", isDirectory: true)
        let destinationURL = moduleURL(for: sourceModule.id)
        defer { try? fileManager.removeItem(at: stagingURL) }

        do {
            try fileManager.createDirectory(at: stagingURL, withIntermediateDirectories: true)
            try fileManager.copyItem(at: source, to: stagedPackageURL)
            _ = try validator.loadExternalModule(from: stagedPackageURL)
            guard !fileManager.fileExists(atPath: destinationURL.path) else {
                throw ModuleError.duplicateID(sourceModule.id)
            }
            try fileManager.moveItem(at: stagedPackageURL, to: destinationURL)
        } catch let error as ModuleError {
            throw error
        } catch {
            throw ModuleError.filesystem("Module import failed: \(error.localizedDescription)")
        }

        reload()
        guard let imported = module(with: sourceModule.id) else {
            throw ModuleError.filesystem("Module imported but could not be reloaded")
        }
        return imported
    }

    func delete(_ id: ModuleID) throws {
        guard let module = module(with: id) else { throw ModuleError.moduleNotFound(id) }
        guard !module.isBuiltIn else { throw ModuleError.cannotDeleteBuiltIn(id) }

        let target = moduleURL(for: id).standardizedFileURL
        guard isInsideManagedRoot(target) else { throw ModuleError.invalidManagedPath }
        guard fileManager.fileExists(atPath: target.path) else { throw ModuleError.moduleNotFound(id) }
        do {
            try fileManager.removeItem(at: target)
        } catch {
            throw ModuleError.filesystem("Module deletion failed: \(error.localizedDescription)")
        }
        defaults.removeObject(forKey: enabledKey(for: id))
        if activeModuleID == id {
            _ = activate(Self.generalID)
        }
        reload()
    }

    func reload() {
        validationMessages = []
        var loaded = [generalModule, musicProductionModule]
        do {
            try ensureModuleRoot()
            let children = try fileManager.contentsOfDirectory(
                at: moduleRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
            for child in children where child.pathExtension == "pandi-module" {
                do {
                    let module = try validator.loadExternalModule(from: child)
                    guard !loaded.contains(where: { $0.id == module.id }) else {
                        validationMessages.append("Duplicate module ID: \(module.id.rawValue)")
                        continue
                    }
                    loaded.append(module)
                } catch {
                    validationMessages.append("\(child.lastPathComponent): \(error.localizedDescription)")
                }
            }
        } catch {
            validationMessages.append(error.localizedDescription)
        }

        // General is always enabled; every other module defaults to enabled
        // until the user switches it off.
        modules = loaded.map { module in
            var result = module
            result.isEnabled = module.id == Self.generalID || defaults.object(forKey: enabledKey(for: module.id)) as? Bool ?? true
            return result
        }
        restoreActiveModule()
    }

    private func restoreActiveModule() {
        let saved = defaults.string(forKey: Keys.activeModuleID).map(ModuleID.init)
        guard let saved, let module = module(with: saved), module.isEnabled else {
            _ = activate(Self.generalID)
            return
        }
        activeModuleID = saved
    }

    private func ensureModuleRoot() throws {
        do {
            try fileManager.createDirectory(at: moduleRoot, withIntermediateDirectories: true)
        } catch {
            throw ModuleError.filesystem("Could not create Pandi module storage: \(error.localizedDescription)")
        }
    }

    private func moduleURL(for id: ModuleID) -> URL {
        moduleRoot.appendingPathComponent("\(id.rawValue).pandi-module", isDirectory: true)
    }

    private func isInsideManagedRoot(_ url: URL) -> Bool {
        let rootPath = moduleRoot.standardizedFileURL.path
        let targetPath = url.standardizedFileURL.path
        return targetPath.hasPrefix(rootPath + "/")
    }

    private func enabledKey(for id: ModuleID) -> String {
        Keys.enabledPrefix + id.rawValue
    }

    private var generalModule: LearningModule {
        LearningModule(
            manifest: ModuleManifest(
                id: Self.generalID,
                name: "General",
                version: "1.0.0",
                icon: "🐼",
                description: "General language-learning context.",
                supportedSourceLanguages: ["en", "zh-Hans", "zh-Hant", "fr"],
                targetLanguage: "zh-Hans"
            ),
            context: ModuleContext(text: "General language learning without specialist domain assumptions."),
            isBuiltIn: true,
            isEnabled: true
        )
    }

    private var musicProductionModule: LearningModule {
        LearningModule(
            manifest: ModuleManifest(
                id: ModuleID("music-production"),
                name: "Music Production",
                version: "1.0.0",
                icon: "🎛",
                description: "Music production, synthesis, mixing, MIDI, and Ableton terminology.",
                supportedSourceLanguages: ["en", "zh-Hans", "zh-Hant", "fr"],
                targetLanguage: "zh-Hans",
                baseModuleID: Self.generalID
            ),
            glossary: BuiltInGlossaries.musicProduction,
            context: ModuleContext(text: "Electronic music production, Ableton Live, synthesis, MIDI, audio effects, mixing, and live performance."),
            isBuiltIn: true,
            isEnabled: true
        )
    }

    private nonisolated static func defaultModuleRoot(fileManager: FileManager) -> URL {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return support.appendingPathComponent("Pandi/Modules", isDirectory: true)
    }
}
