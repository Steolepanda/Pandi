import Foundation

public struct KeyboardLearningSettings: Codable, Equatable, Sendable {
    public var mode: LearningMode
    public var sourceLanguage: String
    public var targetLanguage: String
    public var showsPinyin: Bool
    public var automaticSuggestions: Bool
    public var minimumSuggestionConfidence: Double
    public var activeModuleID: String
    public var autoSaveAcceptedSuggestions: Bool
    public var shareWithKeyboard: Bool

    public init(
        mode: LearningMode = .assist,
        sourceLanguage: String = "en",
        targetLanguage: String = "zh-Hans",
        showsPinyin: Bool = true,
        automaticSuggestions: Bool = true,
        minimumSuggestionConfidence: Double = 0.55,
        activeModuleID: String = "general",
        autoSaveAcceptedSuggestions: Bool = false,
        shareWithKeyboard: Bool = false
    ) {
        self.mode = mode
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.showsPinyin = showsPinyin
        self.automaticSuggestions = automaticSuggestions
        self.minimumSuggestionConfidence = min(1, max(0, minimumSuggestionConfidence))
        self.activeModuleID = activeModuleID
        self.autoSaveAcceptedSuggestions = autoSaveAcceptedSuggestions
        self.shareWithKeyboard = shareWithKeyboard
    }

    public static let `default` = KeyboardLearningSettings()
}
