import AppKit
import Combine
import SwiftUI
import PandiCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var window: NSWindow?
    private var statusItem: NSStatusItem?
    private var shortcutManager: ShortcutManager?
    private var coordinator: InspectionCoordinator?
    private var settingsWindow: SettingsWindowController?
    private let hud = StatusHUD()
    private let pasteMonitor = PasteMonitor()
    private var subscriptions: Set<AnyCancellable> = []
    private var drill: CharacterDrillController?
    private var progressSync: ProgressSyncCenter?
    private var drillRefreshTimer: Timer?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // The notification delegate must be set before launch finishes, so a
        // quiz reply that launches Pandi is delivered.
        let drill = CharacterDrillController(
            glossaryURL: Bundle.main.url(forResource: HanCharacterGlossary.resourceName, withExtension: HanCharacterGlossary.resourceExtension)
        )
        drill.activate()
        self.drill = drill
        // The menu bar app stays running, so sync runs whenever it is turned on.
        let progressSync = ProgressSyncCenter(drill: drill)
        progressSync.update(active: true)
        self.progressSync = progressSync
        // Pandi stays running, so it tops up the planned notifications
        // regularly and after the Mac wakes instead of relying on a launch.
        drillRefreshTimer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { [weak drill] _ in
            MainActor.assumeIsolated { drill?.refresh() }
        }
        NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak drill] _ in drill?.refresh() }
            .store(in: &subscriptions)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Pandi is a persistent utility. Its inspector remains available, but
        // the menu bar item and global commands do not depend on that window.
        NSApp.setActivationPolicy(.accessory)

        let coordinator = InspectionCoordinator()
        self.coordinator = coordinator
        createInspectorWindow(for: coordinator)
        if coordinator.settings.showsInspectorAtLaunch(isAccessibilityTrusted: coordinator.isAccessibilityTrusted) {
            showInspector()
        }
        coordinator.settings.hasLaunchedBefore = true

        let settings = coordinator.settings
        settingsWindow = SettingsWindowController(coordinator: coordinator, drill: drill, sync: progressSync)
        let shortcutManager = ShortcutManager(
            definitions: ShortcutDefinition.definitions(from: settings.shortcuts)
        ) { [weak coordinator] command in
            coordinator?.perform(command)
        }
        self.shortcutManager = shortcutManager
        coordinator.setShortcutStates(shortcutManager.start())

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.title = "🐼"
        // The menu is filled each time it opens, so its checkmarks and keys
        // always match the current settings.
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        statusItem.isVisible = settings.showInMenuBar
        self.statusItem = statusItem

        coordinator.notices
            .sink { [weak self] notice in self?.hud.show(notice) }
            .store(in: &subscriptions)
        // @Published emits before the new value is stored, so each sink uses
        // the emitted value rather than reading the settings back.
        settings.$shortcuts
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] shortcuts in self?.applyShortcuts(shortcuts) }
            .store(in: &subscriptions)
        settings.$isRecordingShortcut
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] isRecording in self?.pauseShortcuts(isRecording) }
            .store(in: &subscriptions)
        settings.$showInMenuBar
            .sink { [weak self] visible in self?.statusItem?.isVisible = visible }
            .store(in: &subscriptions)
        settings.$additiveClipboard
            .combineLatest(settings.$clearAdditiveClipboardOnPaste)
            .sink { [weak self] additive, clearOnPaste in self?.updatePasteMonitor(additive && clearOnPaste) }
            .store(in: &subscriptions)
    }

    private func applyShortcuts(_ shortcuts: [PandiCommand: KeyCombo]) {
        guard let shortcutManager, let coordinator else { return }
        // While a recorder listens, the new keys are registered when it stops.
        let states = shortcutManager.apply(
            ShortcutDefinition.definitions(from: shortcuts),
            register: !coordinator.settings.isRecordingShortcut
        )
        coordinator.setShortcutStates(states)
    }

    private func pauseShortcuts(_ isRecording: Bool) {
        guard let shortcutManager, let coordinator else { return }
        if isRecording {
            shortcutManager.stop()
        } else {
            coordinator.setShortcutStates(shortcutManager.start())
        }
    }

    private func updatePasteMonitor(_ enabled: Bool) {
        if enabled {
            pasteMonitor.start { [weak self] in self?.coordinator?.clearAdditiveClipboardAfterPaste() }
        } else {
            pasteMonitor.stop()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Opening Pandi again while it runs (Finder, Spotlight) shows the
    /// inspector, since a menu-bar utility has no other window to bring back.
    /// It also brings back a hidden menu bar icon, as Settings explains.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if coordinator?.settings.showInMenuBar == false {
            coordinator?.settings.showInMenuBar = true
        }
        showInspector()
        return false
    }

    private func createInspectorWindow(for coordinator: InspectionCoordinator) {
        let view = InspectorView(coordinator: coordinator, settings: coordinator.settings, modules: coordinator.modules)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Pandi Inspector"
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: view)
        window.center()
        self.window = window
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let coordinator else { return }
        let settings = coordinator.settings
        menu.removeAllItems()

        let title = NSMenuItem(title: "🐼 Pandi", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)

        let current = NSMenuItem(title: "Current Module", action: nil, keyEquivalent: "")
        let moduleMenu = NSMenu()
        for module in coordinator.modules.enabledModules {
            let item = NSMenuItem(
                title: "\(module.icon) \(module.name)",
                action: #selector(selectModule(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = module.id.rawValue
            item.state = module.id == coordinator.modules.activeModuleID ? .on : .off
            moduleMenu.addItem(item)
        }
        current.submenu = moduleMenu
        menu.addItem(current)
        menu.addItem(.separator())

        for command in [PandiCommand.learnUnderCursor, .learnSelection, .learnScreenRegion, .learnClipboard] {
            menu.addItem(commandItem(command))
        }
        menu.addItem(.separator())
        for command in [PandiCommand.captureText, .captureLastSelection, .captureWithoutLineBreaks, .captureWithLineBreaks, .captureWithSpeech, .readBarcode] {
            menu.addItem(commandItem(command))
        }
        menu.addItem(.separator())
        menu.addItem(toggleItem("Keep Line Breaks", isOn: settings.keepLineBreaks, action: #selector(toggleKeepLineBreaks)))
        menu.addItem(toggleItem("Text to Speech", isOn: settings.speakCapturedText, action: #selector(toggleTextToSpeech)))
        let additive = commandItem(.toggleAdditiveClipboard)
        additive.title = "Additive Clipboard"
        additive.state = settings.additiveClipboard ? .on : .off
        menu.addItem(additive)
        menu.addItem(commandItem(.clearAdditiveClipboard))
        menu.addItem(commandItem(.stopSpeaking))
        menu.addItem(.separator())
        menu.addItem(menuItem("Add Module…", action: #selector(addModule)))
        menu.addItem(menuItem("Modules / Inspector…", action: #selector(showInspector)))
        let settingsItem = menuItem("Settings…", action: #selector(showSettings))
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(menuItem("Quit Pandi", action: #selector(quitPandi)))
    }

    private func menuItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func toggleItem(_ title: String, isOn: Bool, action: Selector) -> NSMenuItem {
        let item = menuItem(title, action: action)
        item.state = isOn ? .on : .off
        return item
    }

    /// A command, with its global shortcut shown as a reminder.
    private func commandItem(_ command: PandiCommand) -> NSMenuItem {
        let item = menuItem(command.title, action: #selector(performCommand(_:)))
        item.representedObject = command.rawValue
        if let combo = coordinator?.settings.shortcuts[command], !combo.menuKeyEquivalent.isEmpty {
            item.keyEquivalent = combo.menuKeyEquivalent
            item.keyEquivalentModifierMask = combo.modifierFlags
        }
        return item
    }

    @objc private func toggleKeepLineBreaks() {
        coordinator?.settings.keepLineBreaks.toggle()
    }

    @objc private func toggleTextToSpeech() {
        coordinator?.settings.speakCapturedText.toggle()
    }

    @objc func showSettings() {
        settingsWindow?.show()
    }

    @objc private func selectModule(_ sender: NSMenuItem) {
        guard let rawID = sender.representedObject as? String else { return }
        coordinator?.activateModule(ModuleID(rawID))
    }

    @objc private func performCommand(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let command = PandiCommand(rawValue: rawValue) else { return }
        coordinator?.perform(command)
    }

    @objc private func showInspector() {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func addModule() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Import Module"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        coordinator?.importModule(from: url)
    }

    @objc private func quitPandi() {
        NSApp.terminate(nil)
    }
}
