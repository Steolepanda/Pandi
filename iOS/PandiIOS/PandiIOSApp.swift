import PandiCore
import SwiftUI
import UIKit

@main
struct PandiIOSApp: App {
    @UIApplicationDelegateAdaptor(PandiIOSAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            PandiRootView(store: appDelegate.store, drill: appDelegate.drill, sync: appDelegate.sync)
        }
    }
}

/// Owns the long-lived objects so the notification delegate is in place
/// before launch finishes: a quiz reply can launch Pandi in the background.
@MainActor
final class PandiIOSAppDelegate: NSObject, UIApplicationDelegate {
    let store = IOSAppStore()
    private(set) lazy var drill: CharacterDrillController = CharacterDrillController(
        glossaryURL: Bundle.main.url(forResource: "HanCharacterGlosses", withExtension: "tsv"),
        personalCharacters: { [weak store] in
            guard let store else { return [] }
            return store.ledger.savedVocabulary.values
                .sorted { $0.savedAt < $1.savedAt }
                .map(\.chinese)
        }
    )

    private(set) lazy var sync = ProgressSyncCenter(drill: drill)

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        drill.activate()
        _ = sync
        return true
    }
}
