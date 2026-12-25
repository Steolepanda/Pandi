import Combine
import Foundation

@MainActor
final class PandiSettings: ObservableObject {
    private let defaults: UserDefaults

    private enum Keys {
        static let showDiagnostics = "Pandi.settings.showDiagnostics"
        static let debugLogging = "Pandi.settings.debugLogging"
        static let showTextSniperConfirmation = "Pandi.settings.showTextSniperConfirmation"
        static let hasLaunchedBefore = "Pandi.hasLaunchedBefore"
        static let legacyLearnUnderCursorShortcut = "Pandi.settings.learnUnderCursorShortcut"
        static let shortcuts = "Pandi.settings.shortcuts"
        static let captureModeKeys = "Pandi.settings.captureModeKeys"
        static let showInMenuBar = "Pandi.settings.showInMenuBar"
        static let playSounds = "Pandi.settings.playSounds"
        static let openLinksAutomatically = "Pandi.settings.openLinksAutomatically"
        static let recognitionLanguage = "Pandi.settings.recognitionLanguage"
        static let detectsLanguageAutomatically = "Pandi.settings.detectsLanguageAutomatically"
        static let customWords = "Pandi.settings.customWords"
        static let keepLineBreaks = "Pandi.settings.keepLineBreaks"
        static let additiveClipboard = "Pandi.settings.additiveClipboard"
        static let clearAdditiveClipboardOnPaste = "Pandi.settings.clearAdditiveClipboardOnPaste"
        static let speakCapturedText = "Pandi.settings.speakCapturedText"
        static let speechRate = "Pandi.settings.speechRate"
    }

    static let speechRateRange: ClosedRange<Double> = 90...450

    /// Global hot keys. A command without an entry has no shortcut.
    @Published var shortcuts: [PandiCommand: KeyCombo] {
        didSet { store(shortcuts, forKey: Keys.shortcuts, allKeys: PandiCommand.allCases) }
    }

    /// Keys that flip an option while the Capture Text overlay is showing.
    @Published var captureModeKeys: [CaptureModeOption: KeyCombo] {
        didSet { store(captureModeKeys, forKey: Keys.captureModeKeys, allKeys: CaptureModeOption.allCases) }
    }

    /// True while a shortcut recorder is listening, so global hot keys are
    /// paused and the pressed keys reach the recorder. Not persisted.
    @Published var isRecordingShortcut = false

    @Published var showDiagnostics: Bool {
        didSet { defaults.set(showDiagnostics, forKey: Keys.showDiagnostics) }
    }

    @Published var debugLogging: Bool {
        didSet { defaults.set(debugLogging, forKey: Keys.debugLogging) }
    }

    @Published var showTextSniperConfirmation: Bool {
        didSet { defaults.set(showTextSniperConfirmation, forKey: Keys.showTextSniperConfirmation) }
    }

    @Published var showInMenuBar: Bool {
        didSet { defaults.set(showInMenuBar, forKey: Keys.showInMenuBar) }
    }

    @Published var playSounds: Bool {
        didSet { defaults.set(playSounds, forKey: Keys.playSounds) }
    }

    /// Opens captured text that is exactly one web link.
    @Published var openLinksAutomatically: Bool {
        didSet { defaults.set(openLinksAutomatically, forKey: Keys.openLinksAutomatically) }
    }

    /// A Vision language identifier to recognize first, or empty for Pandi's
    /// default set (English, French, and both Chinese scripts).
    @Published var recognitionLanguage: String {
        didSet {
            defaults.set(recognitionLanguage, forKey: Keys.recognitionLanguage)
            updateOCRConfiguration()
        }
    }

    @Published var detectsLanguageAutomatically: Bool {
        didSet {
            defaults.set(detectsLanguageAutomatically, forKey: Keys.detectsLanguageAutomatically)
            updateOCRConfiguration()
        }
    }

    /// Comma- or line-separated words that Vision's language correction
    /// prefers over its standard lexicon.
    @Published var customWords: String {
        didSet {
            defaults.set(customWords, forKey: Keys.customWords)
            updateOCRConfiguration()
        }
    }

    @Published var keepLineBreaks: Bool {
        didSet { defaults.set(keepLineBreaks, forKey: Keys.keepLineBreaks) }
    }

    /// Capture Text appends to the text collected so far instead of
    /// replacing the clipboard.
    @Published var additiveClipboard: Bool {
        didSet { defaults.set(additiveClipboard, forKey: Keys.additiveClipboard) }
    }

    /// Starts a new additive collection after each Command–V.
    @Published var clearAdditiveClipboardOnPaste: Bool {
        didSet { defaults.set(clearAdditiveClipboardOnPaste, forKey: Keys.clearAdditiveClipboardOnPaste) }
    }

    @Published var speakCapturedText: Bool {
        didSet { defaults.set(speakCapturedText, forKey: Keys.speakCapturedText) }
    }

    /// Words per minute.
    @Published var speechRate: Double {
        didSet { defaults.set(speechRate, forKey: Keys.speechRate) }
    }

    /// Read by the OCR service, which runs off the main actor.
    let ocrConfiguration = OCRConfigurationStore()

    /// Set after the first launch, so later launches (including Launch at
    /// Login) start quietly in the menu bar.
    var hasLaunchedBefore: Bool {
        get { defaults.bool(forKey: Keys.hasLaunchedBefore) }
        set { defaults.set(newValue, forKey: Keys.hasLaunchedBefore) }
    }

    /// The inspector opens on the first launch and whenever Accessibility is
    /// missing, because no shortcut can work without it.
    func showsInspectorAtLaunch(isAccessibilityTrusted: Bool) -> Bool {
        !hasLaunchedBefore || !isAccessibilityTrusted
    }

    var customWordList: [String] {
        Self.parseCustomWords(customWords)
    }

    static func parseCustomWords(_ text: String) -> [String] {
        var seen: Set<String> = []
        return text
            .components(separatedBy: CharacterSet(charactersIn: ",，、\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showDiagnostics = defaults.object(forKey: Keys.showDiagnostics) as? Bool ?? true
        debugLogging = defaults.object(forKey: Keys.debugLogging) as? Bool ?? false
        showTextSniperConfirmation = defaults.object(forKey: Keys.showTextSniperConfirmation) as? Bool ?? true
        showInMenuBar = defaults.object(forKey: Keys.showInMenuBar) as? Bool ?? true
        playSounds = defaults.object(forKey: Keys.playSounds) as? Bool ?? false
        openLinksAutomatically = defaults.object(forKey: Keys.openLinksAutomatically) as? Bool ?? false
        recognitionLanguage = defaults.string(forKey: Keys.recognitionLanguage) ?? ""
        detectsLanguageAutomatically = defaults.object(forKey: Keys.detectsLanguageAutomatically) as? Bool ?? true
        customWords = defaults.string(forKey: Keys.customWords) ?? ""
        keepLineBreaks = defaults.object(forKey: Keys.keepLineBreaks) as? Bool ?? true
        additiveClipboard = defaults.object(forKey: Keys.additiveClipboard) as? Bool ?? false
        clearAdditiveClipboardOnPaste = defaults.object(forKey: Keys.clearAdditiveClipboardOnPaste) as? Bool ?? false
        speakCapturedText = defaults.object(forKey: Keys.speakCapturedText) as? Bool ?? false
        let rate = defaults.object(forKey: Keys.speechRate) as? Double ?? 180
        speechRate = min(max(rate, Self.speechRateRange.lowerBound), Self.speechRateRange.upperBound)

        var shortcuts = Self.load(
            forKey: Keys.shortcuts,
            from: defaults,
            allKeys: PandiCommand.allCases,
            default: { $0.defaultCombo }
        )
        if defaults.data(forKey: Keys.shortcuts) == nil,
           let legacy = defaults.string(forKey: Keys.legacyLearnUnderCursorShortcut)
            .flatMap(LegacyLearnUnderCursorShortcut.init(rawValue:)) {
            shortcuts[.learnUnderCursor] = legacy.combo
        }
        self.shortcuts = shortcuts
        captureModeKeys = Self.load(
            forKey: Keys.captureModeKeys,
            from: defaults,
            allKeys: CaptureModeOption.allCases,
            default: { $0.defaultCombo }
        )
        updateOCRConfiguration()
    }

    // MARK: Shortcut storage

    /// Stored as every key mapped to a combo or null, so a shortcut the user
    /// cleared stays cleared while a command added later gets its default.
    private func store<Key: RawRepresentable>(_ combos: [Key: KeyCombo], forKey key: String, allKeys: [Key]) where Key.RawValue == String {
        var stored: [String: KeyCombo?] = [:]
        for item in allKeys { stored[item.rawValue] = .some(combos[item]) }
        if let data = try? JSONEncoder().encode(stored) {
            defaults.set(data, forKey: key)
        }
    }

    private static func load<Key: RawRepresentable & Hashable>(
        forKey key: String,
        from defaults: UserDefaults,
        allKeys: [Key],
        default defaultCombo: (Key) -> KeyCombo?
    ) -> [Key: KeyCombo] where Key.RawValue == String {
        let stored = defaults.data(forKey: key)
            .flatMap { try? JSONDecoder().decode([String: KeyCombo?].self, from: $0) } ?? [:]
        var result: [Key: KeyCombo] = [:]
        for item in allKeys {
            if let entry = stored[item.rawValue] {
                result[item] = entry
            } else {
                result[item] = defaultCombo(item)
            }
        }
        return result
    }

    private func updateOCRConfiguration() {
        ocrConfiguration.update(OCRConfiguration(
            primaryLanguage: recognitionLanguage.isEmpty ? nil : recognitionLanguage,
            automaticallyDetectsLanguage: detectsLanguageAutomatically,
            customWords: customWordList
        ))
    }
}
