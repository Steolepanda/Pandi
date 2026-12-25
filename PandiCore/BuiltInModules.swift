import Foundation

public enum BuiltInModules {
    public static let generalID = ModuleID("general")
    public static let musicProductionID = ModuleID("music-production")

    public static let general = LearningModule(
        manifest: ModuleManifest(
            id: generalID,
            name: "General",
            version: "1.0.0",
            icon: "🐼",
            description: "General language-learning context.",
            supportedSourceLanguages: ["en", "zh-Hans", "zh-Hant", "fr"],
            targetLanguage: "zh-Hans"
        ),
        glossary: BuiltInGlossaries.general,
        context: ModuleContext(text: "General language learning without specialist domain assumptions."),
        isBuiltIn: true,
        isEnabled: true
    )

    public static let musicProduction = LearningModule(
        manifest: ModuleManifest(
            id: musicProductionID,
            name: "Music Production",
            version: "1.0.0",
            icon: "🎛",
            description: "Music production, synthesis, mixing, MIDI, audio effects, and Ableton Live terminology.",
            supportedSourceLanguages: ["en", "zh-Hans", "zh-Hant", "fr"],
            targetLanguage: "zh-Hans",
            baseModuleID: generalID
        ),
        glossary: BuiltInGlossaries.musicProduction,
        context: ModuleContext(text: "Electronic music production, Ableton Live, synthesis, MIDI, audio effects, mixing, and live performance."),
        isBuiltIn: true,
        isEnabled: true
    )
}

public enum ModuleKnowledgeBuilder {
    public static func build(activeModule: LearningModule, modules: [LearningModule]) -> ModuleKnowledge {
        var chain: [LearningModule] = []
        var visited = Set<ModuleID>()
        let lookup = Dictionary(uniqueKeysWithValues: modules.map { ($0.id, $0) })
        var cursor: LearningModule? = activeModule
        while let current = cursor, visited.insert(current.id).inserted {
            chain.append(current)
            cursor = current.baseModuleID.flatMap { lookup[$0] }
        }
        return ModuleKnowledge(
            moduleID: activeModule.id,
            moduleName: activeModule.name,
            targetLanguage: activeModule.manifest.targetLanguage,
            supportedSourceLanguages: activeModule.manifest.supportedSourceLanguages,
            glossary: chain.flatMap { module in
                module.glossary.map { ScopedGlossaryEntry(moduleID: module.id, entry: $0) }
            },
            moduleContext: chain.compactMap(\.context).map { String($0.text.prefix(300)) }
        )
    }
}
