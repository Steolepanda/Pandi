import Combine
import Foundation
import PandiCore

@MainActor
final class ModuleManager: ObservableObject {
    static let generalID = BuiltInModules.generalID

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
        return ModuleKnowledgeBuilder.build(activeModule: root, modules: modules)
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
        BuiltInModules.general
    }

    private var musicProductionModule: LearningModule {
        BuiltInModules.musicProduction
    }

    private nonisolated static func defaultModuleRoot(fileManager: FileManager) -> URL {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return support.appendingPathComponent("Pandi/Modules", isDirectory: true)
    }
}
