import Foundation

struct ModuleID: Hashable, Codable, Sendable, CustomStringConvertible {
    let rawValue: String

    init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.rawValue = try container.decode(String.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    var description: String { rawValue }
}

struct LocalizedText: Codable, Hashable, Identifiable, Sendable {
    let language: String
    let text: String

    var id: String { "\(language):\(text)" }
}

struct GlossaryEntry: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let term: String
    let language: String
    let translations: [LocalizedText]
    let definition: String?
    let domainDefinition: String?
    let aliases: [String]
    let tags: [String]

    init(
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
    init(from decoder: Decoder) throws {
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

struct ModuleContext: Codable, Hashable, Sendable {
    let text: String
}

struct ModuleManifest: Codable, Hashable, Sendable {
    let schemaVersion: Int
    let id: ModuleID
    let name: String
    let version: String
    let icon: String
    let description: String
    let supportedSourceLanguages: [String]
    let targetLanguage: String
    let baseModuleID: ModuleID?

    init(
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

struct LearningModule: Codable, Hashable, Identifiable, Sendable {
    let manifest: ModuleManifest
    let glossary: [GlossaryEntry]
    let context: ModuleContext?
    let isBuiltIn: Bool
    var isEnabled: Bool

    var id: ModuleID { manifest.id }
    var name: String { manifest.name }
    var icon: String { manifest.icon }
    var version: String { manifest.version }
    var description: String { manifest.description }
    var baseModuleID: ModuleID? { manifest.baseModuleID }

    init(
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
struct ScopedGlossaryEntry: Equatable, Sendable {
    let moduleID: ModuleID
    let entry: GlossaryEntry
}

/// Immutable snapshot of what the active module knows, handed to the
/// learning engine so it never touches `ModuleManager` state directly.
struct ModuleKnowledge: Equatable, Sendable {
    let moduleID: ModuleID
    let moduleName: String
    let targetLanguage: String
    let supportedSourceLanguages: [String]
    /// Active module entries first, then each base module in order.
    let glossary: [ScopedGlossaryEntry]
}
