import Foundation

public struct ModuleID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.rawValue = try container.decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }
}

public struct LocalizedText: Codable, Hashable, Identifiable, Sendable {
    public let language: String
    public let text: String

    public var id: String { "\(language):\(text)" }

    public init(language: String, text: String) {
        self.language = language
        self.text = text
    }
}

public struct GlossaryEntry: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let term: String
    public let language: String
    public let translations: [LocalizedText]
    public let definition: String?
    public let domainDefinition: String?
    public let aliases: [String]
    public let tags: [String]

    public init(
        id: String,
        term: String,
        language: String,
        translations: [LocalizedText] = [],
        definition: String? = nil,
        domainDefinition: String? = nil,
        aliases: [String] = [],
        tags: [String] = []
    ) {
        self.id = id
        self.term = term
        self.language = language
        self.translations = translations
        self.definition = definition
        self.domainDefinition = domainDefinition
        self.aliases = aliases
        self.tags = tags
    }

    private enum CodingKeys: String, CodingKey {
        case id, term, language, translations, definition, domainDefinition, aliases, tags
    }

    /// `translations`, `aliases`, and `tags` may be omitted in hand-written
    /// glossary files; they default to empty lists.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        term = try container.decode(String.self, forKey: .term)
        language = try container.decode(String.self, forKey: .language)
        translations = try container.decodeIfPresent([LocalizedText].self, forKey: .translations) ?? []
        definition = try container.decodeIfPresent(String.self, forKey: .definition)
        domainDefinition = try container.decodeIfPresent(String.self, forKey: .domainDefinition)
        aliases = try container.decodeIfPresent([String].self, forKey: .aliases) ?? []
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
    }
}

public struct ModuleContext: Codable, Hashable, Sendable {
    public let text: String

    public init(text: String) { self.text = text }
}

public struct ModuleManifest: Codable, Hashable, Sendable {
    public let schemaVersion: Int
    public let id: ModuleID
    public let name: String
    public let version: String
    public let icon: String
    public let description: String
    public let supportedSourceLanguages: [String]
    public let targetLanguage: String
    public let baseModuleID: ModuleID?

    public init(
        schemaVersion: Int = 1,
        id: ModuleID,
        name: String,
        version: String,
        icon: String,
        description: String,
        supportedSourceLanguages: [String],
        targetLanguage: String,
        baseModuleID: ModuleID? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.version = version
        self.icon = icon
        self.description = description
        self.supportedSourceLanguages = supportedSourceLanguages
        self.targetLanguage = targetLanguage
        self.baseModuleID = baseModuleID
    }
}

public struct LearningModule: Codable, Hashable, Identifiable, Sendable {
    public let manifest: ModuleManifest
    public let glossary: [GlossaryEntry]
    public let context: ModuleContext?
    public let isBuiltIn: Bool
    public var isEnabled: Bool

    public var id: ModuleID { manifest.id }
    public var name: String { manifest.name }
    public var icon: String { manifest.icon }
    public var version: String { manifest.version }
    public var description: String { manifest.description }
    public var baseModuleID: ModuleID? { manifest.baseModuleID }

    public init(
        manifest: ModuleManifest,
        glossary: [GlossaryEntry] = [],
        context: ModuleContext? = nil,
        isBuiltIn: Bool,
        isEnabled: Bool = true
    ) {
        self.manifest = manifest
        self.glossary = glossary
        self.context = context
        self.isBuiltIn = isBuiltIn
        self.isEnabled = isEnabled
    }
}

/// A glossary entry together with the module that supplied it.
public struct ScopedGlossaryEntry: Codable, Equatable, Sendable {
    public let moduleID: ModuleID
    public let entry: GlossaryEntry

    public init(moduleID: ModuleID, entry: GlossaryEntry) {
        self.moduleID = moduleID
        self.entry = entry
    }
}

/// Immutable snapshot of what the active module knows, handed to the
/// learning engine so it never touches `ModuleManager` state directly.
public struct ModuleKnowledge: Codable, Equatable, Sendable {
    public let moduleID: ModuleID
    public let moduleName: String
    public let targetLanguage: String
    public let supportedSourceLanguages: [String]
    /// Active module entries first, then each base module in order.
    public let glossary: [ScopedGlossaryEntry]
    /// Short domain notes, with the active module first.
    public let moduleContext: [String]

    public init(
        moduleID: ModuleID,
        moduleName: String,
        targetLanguage: String,
        supportedSourceLanguages: [String],
        glossary: [ScopedGlossaryEntry],
        moduleContext: [String]
    ) {
        self.moduleID = moduleID
        self.moduleName = moduleName
        self.targetLanguage = targetLanguage
        self.supportedSourceLanguages = supportedSourceLanguages
        self.glossary = glossary
        self.moduleContext = moduleContext
    }
}
