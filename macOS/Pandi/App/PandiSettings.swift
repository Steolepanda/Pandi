import Combine
import Foundation

@MainActor
final class PandiSettings: ObservableObject {
    private let defaults: UserDefaults

    private enum Keys {
        static let showDiagnostics = "Pandi.settings.showDiagnostics"
        static let debugLogging = "Pandi.settings.debugLogging"
        static let showTextSniperConfirmation = "Pandi.settings.showTextSniperConfirmation"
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

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showDiagnostics = defaults.object(forKey: Keys.showDiagnostics) as? Bool ?? true
        debugLogging = defaults.object(forKey: Keys.debugLogging) as? Bool ?? false
        showTextSniperConfirmation = defaults.object(forKey: Keys.showTextSniperConfirmation) as? Bool ?? true
    }
}
