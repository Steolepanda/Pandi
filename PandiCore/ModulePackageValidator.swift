import Foundation

public enum ModuleError: LocalizedError, Equatable {
    case invalidPackage(String)
    case unsupportedSchema(Int)
    case duplicateID(ModuleID)
    case moduleNotFound(ModuleID)
    case cannotDeleteBuiltIn(ModuleID)
    case invalidManagedPath
    case filesystem(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidPackage(message): return "Invalid Pandi module: \(message)"
        case let .unsupportedSchema(version): return "Unsupported Pandi module schema version \(version)."
        case let .duplicateID(id): return "A module with ID \"\(id.rawValue)\" is already installed."
        case let .moduleNotFound(id): return "Module \"\(id.rawValue)\" was not found."
        case let .cannotDeleteBuiltIn(id): return "Built-in module \"\(id.rawValue)\" cannot be deleted."
        case .invalidManagedPath: return "The module path is outside Pandi's managed module directory."
        case let .filesystem(message): return message
        }
    }
}

public struct ModulePackageValidator {
    public static let currentSchemaVersion = 1
    public static let manifestFileName = "manifest.json"
    public static let glossaryFileName = "glossary.json"
    public static let contextFileName = "context.md"

    private let fileManager: FileManager
    private let decoder: JSONDecoder

    public init(fileManager: FileManager = .default, decoder: JSONDecoder = JSONDecoder()) {
        self.fileManager = fileManager
        self.decoder = decoder
    }

    public func loadExternalModule(from packageURL: URL) throws -> LearningModule {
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
        return LearningModule(manifest: manifest, glossary: glossary, context: context, isBuiltIn: false)
    }

    public func validate(_ manifest: ModuleManifest) throws {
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

    public func isValidID(_ id: ModuleID) -> Bool {
        id.rawValue.range(of: "^[a-z0-9]+(?:-[a-z0-9]+)*$", options: .regularExpression) != nil
    }

    private func loadGlossary(from packageURL: URL, manifest: ModuleManifest) throws -> [GlossaryEntry] {
        let url = packageURL.appendingPathComponent(Self.glossaryFileName)
        guard fileManager.fileExists(atPath: url.path) else { return [] }
        do {
            return try decoder.decode([GlossaryEntry].self, from: Data(contentsOf: url))
        } catch {
            throw ModuleError.invalidPackage("glossary.json could not be decoded for \(manifest.id.rawValue)")
        }
    }

    private func loadContext(from packageURL: URL) throws -> ModuleContext? {
        let url = packageURL.appendingPathComponent(Self.contextFileName)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        do {
            return ModuleContext(text: try String(contentsOf: url, encoding: .utf8))
        } catch {
            throw ModuleError.invalidPackage("context.md could not be read")
        }
    }
}
