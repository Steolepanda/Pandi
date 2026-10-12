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
        static let learnUnderCursorShortcut = "Pandi.settings.learnUnderCursorShortcut"
    }

    @Published var learnUnderCursorShortcut: LearnUnderCursorShortcut {
        didSet { defaults.set(learnUnderCursorShortcut.rawValue, forKey: Keys.learnUnderCursorShortcut) }
    }

    @Published var showDiagnostics: Bool {
        didSet { defaults.set(showDiagnostics, forKey: Keys.showDiagnostics) }
    }

    @Published var debugLogging: Bool {
        didSet { defaults.set(debugLogging, forKey: Keys.debugLogging) }
    }

    @Published var showTextSniperConfirmation: Bool {
        didSet { defaults.set(showTextSniperConfirmation, forKey: Keys.showTextSniperConfirmation) }
    }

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

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showDiagnostics = defaults.object(forKey: Keys.showDiagnostics) as? Bool ?? true
        debugLogging = defaults.object(forKey: Keys.debugLogging) as? Bool ?? false
        showTextSniperConfirmation = defaults.object(forKey: Keys.showTextSniperConfirmation) as? Bool ?? true
        learnUnderCursorShortcut = defaults.string(forKey: Keys.learnUnderCursorShortcut)
            .flatMap(LearnUnderCursorShortcut.init(rawValue:)) ?? .optionSpace
    }
}
