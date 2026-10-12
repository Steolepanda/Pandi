import AppKit
import Combine
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var statusItem: NSStatusItem?
    private var shortcutManager: ShortcutManager?
    private var coordinator: InspectionCoordinator?
    private let hud = StatusHUD()
    private var subscriptions: Set<AnyCancellable> = []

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

        let shortcutManager = ShortcutManager(
            definitions: ShortcutDefinition.definitions(learnUnderCursor: coordinator.settings.learnUnderCursorShortcut)
        ) { [weak coordinator] command in
            coordinator?.perform(command)
        }
        self.shortcutManager = shortcutManager
        coordinator.setShortcutStates(shortcutManager.start())

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem?.button?.title = "🐼"
        rebuildMenuBar()

        // @Published emits before the new value is stored, so hop to the next
        // main-queue turn before reading module state.
        coordinator.modules.$modules
            .combineLatest(coordinator.modules.$activeModuleID)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.rebuildMenuBar() }
            .store(in: &subscriptions)
        coordinator.notices
            .sink { [weak self] notice in self?.hud.show(notice) }
            .store(in: &subscriptions)
        coordinator.settings.$learnUnderCursorShortcut
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] choice in self?.moveLearnUnderCursor(to: choice) }
            .store(in: &subscriptions)
    }

    private func moveLearnUnderCursor(to choice: LearnUnderCursorShortcut) {
        guard let shortcutManager, let coordinator else { return }
        shortcutManager.replace(with: choice.definition)
        coordinator.setShortcutStates(shortcutManager.states)
        rebuildMenuBar()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Opening Pandi again while it runs (Finder, Spotlight) shows the
    /// inspector, since a menu-bar utility has no other window to bring back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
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

    private func rebuildMenuBar() {
        guard let statusItem, let coordinator else { return }
        let menu = NSMenu()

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

        for command in PandiCommand.allCases {
            let item = menuItem(command.title, action: #selector(performCommand(_:)))
            item.representedObject = command.rawValue
            applyKeyEquivalent(for: command, to: item)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(menuItem("Add Module…", action: #selector(addModule)))
        menu.addItem(menuItem("Modules / Inspector…", action: #selector(showInspector)))

        let login = menuItem("Launch Pandi at Login", action: #selector(toggleLaunchAtLogin))
        login.state = launchAtLoginEnabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(menuItem("Quit Pandi", action: #selector(quitPandi)))

        statusItem.menu = menu
    }

    private func menuItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    /// Shows the global shortcut next to the menu item as a reminder.
    private func applyKeyEquivalent(for command: PandiCommand, to item: NSMenuItem) {
        switch command {
        case .learnUnderCursor:
            item.keyEquivalent = " "
            switch coordinator?.settings.learnUnderCursorShortcut ?? .optionSpace {
            case .optionSpace: item.keyEquivalentModifierMask = [.option]
            case .controlOptionSpace: item.keyEquivalentModifierMask = [.control, .option]
            case .shiftOptionSpace: item.keyEquivalentModifierMask = [.shift, .option]
            }
        case .learnSelection:
            item.keyEquivalent = "1"
            item.keyEquivalentModifierMask = [.command, .shift]
        case .captureText:
            item.keyEquivalent = "2"
            item.keyEquivalentModifierMask = [.command, .shift]
        case .learnClipboard:
            break
        }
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

    @objc private func toggleLaunchAtLogin() {
        do {
            if launchAtLoginEnabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
            rebuildMenuBar()
        } catch {
            coordinator?.status = "Launch at Login could not be changed: \(error.localizedDescription)"
        }
    }

    @objc private func quitPandi() {
        NSApp.terminate(nil)
    }

    private var launchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }
}
