import AppKit
import PandiCore
import ServiceManagement
import SwiftUI

/// Pandi's Settings window: General, Custom Words, Shortcuts, and Characters tabs in a
/// preferences-style toolbar.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let coordinator: InspectionCoordinator
    private let drill: CharacterDrillController?
    private let sync: ProgressSyncCenter?
    private let recording: ShortcutRecordingSession
    private var window: NSWindow?

    init(coordinator: InspectionCoordinator, drill: CharacterDrillController?, sync: ProgressSyncCenter?) {
        self.coordinator = coordinator
        self.drill = drill
        self.sync = sync
        recording = ShortcutRecordingSession(settings: coordinator.settings)
    }

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        recording.stop()
    }

    private func makeWindow() -> NSWindow {
        let settings = coordinator.settings
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(tab(
            "General",
            symbol: "gearshape",
            GeneralSettingsView(settings: settings, coordinator: coordinator)
        ))
        tabs.addTabViewItem(tab(
            "Custom Words",
            symbol: "text.badge.checkmark",
            CustomWordsSettingsView(settings: settings)
        ))
        tabs.addTabViewItem(tab(
            "Shortcuts",
            symbol: "command",
            ShortcutsSettingsView(settings: settings, coordinator: coordinator, recording: recording)
        ))
        if let drill {
            tabs.addTabViewItem(tab(
                "Characters",
                symbol: "bell.badge",
                CharacterDrillSettingsView(drill: drill, sync: sync)
            ))
        }

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    private func tab<Content: View>(_ label: String, symbol: String, _ view: Content) -> NSTabViewItem {
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = .preferredContentSize
        // The toolbar tab style shows the selected tab's title in the window.
        controller.title = label
        let item = NSTabViewItem(viewController: controller)
        item.label = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        return item
    }
}

enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

// MARK: General

private struct GeneralSettingsView: View {
    @ObservedObject var settings: PandiSettings
    let coordinator: InspectionCoordinator
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchAtLoginError: String?
    private let languages = OCRLanguageConfiguration.supportedLanguages()

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                label("System:")
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Launch at Login", isOn: Binding(
                        get: { launchAtLogin },
                        set: { setLaunchAtLogin($0) }
                    ))
                    if let launchAtLoginError {
                        note(launchAtLoginError).foregroundStyle(.orange)
                    }
                    Toggle("Show in Menu Bar", isOn: $settings.showInMenuBar)
                    note("To show the menu bar icon again, open Pandi from the Applications folder or Spotlight.")
                    Toggle("Play sound after a capture", isOn: $settings.playSounds)
                    Toggle("Show confirmation after a capture", isOn: $settings.showTextSniperConfirmation)
                    Toggle("Open captured links automatically", isOn: $settings.openLinksAutomatically)
                    note("Only when the captured text is a single web address.")
                }
            }
            divider()
            GridRow {
                label("Recognition Language:")
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Recognition Language", selection: $settings.recognitionLanguage) {
                        Text("Pandi default (English, French, Chinese)").tag("")
                        Divider()
                        ForEach(languages, id: \.self) { language in
                            Text(Self.displayName(for: language)).tag(language)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 300)
                    note("Primary text recognition language.")
                    Toggle("Automatically Detect Language", isOn: $settings.detectsLanguageAutomatically)
                }
            }
            divider()
            GridRow {
                label("Capture Text:")
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Keep Line Breaks", isOn: $settings.keepLineBreaks)
                    Toggle("Read captured text aloud", isOn: $settings.speakCapturedText)
                    note("Defaults for Capture Text. The Capture Text mode keys in Shortcuts flip them while you select.")
                }
            }
            divider()
            GridRow {
                label("Additive Clipboard:")
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Add captures to the clipboard", isOn: $settings.additiveClipboard)
                    Toggle("Clear Automatically", isOn: $settings.clearAdditiveClipboardOnPaste)
                        .disabled(!settings.additiveClipboard)
                    note("The collection starts over after each ⌘V in another app. Needs Accessibility access.")
                }
            }
            divider()
            GridRow {
                label("Text to Speech Rate:")
                VStack(alignment: .center, spacing: 4) {
                    Slider(
                        value: $settings.speechRate,
                        in: PandiSettings.speechRateRange,
                        step: 30
                    ) {
                        Text("Text to Speech Rate")
                    }
                    .labelsHidden()
                    Text("\(Int(settings.speechRate)) WPM")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .frame(width: 300)
            }
            divider()
            GridRow {
                label("About:")
                VStack(alignment: .leading, spacing: 8) {
                    Text("Pandi \(Self.version)")
                    note("Recognition, translation, and speech run on this Mac.")
                }
            }
        }
        .padding(24)
        .frame(width: 600)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = "Launch at Login could not be changed: \(error.localizedDescription)"
        }
        launchAtLogin = LaunchAtLogin.isEnabled
    }

    private func label(_ text: String) -> some View {
        Text(text).gridColumnAlignment(.trailing)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func divider() -> some View {
        Divider().gridCellUnsizedAxes(.horizontal).padding(.vertical, 4)
    }

    static func displayName(for language: String) -> String {
        let name = Locale.current.localizedString(forIdentifier: language) ?? language
        return "\(name) (\(language))"
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(short) (\(build))"
    }
}

// MARK: Custom Words

private struct CustomWordsSettingsView: View {
    @ObservedObject var settings: PandiSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("If the text you're recognizing uses domain-specific jargon, such as music production or technical terms, you can tailor the language correction's behavior with a Custom Words list. Words in the list take precedence over the standard lexicon.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $settings.customWords)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(4)
                if settings.customWords.isEmpty {
                    Text("Type custom words separated by commas…")
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .allowsHitTesting(false)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(nsColor: .separatorColor)))
            .frame(height: 220)
            Text(wordCount)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 600)
    }

    private var wordCount: String {
        let count = settings.customWordList.count
        return count == 1 ? "1 custom word" : "\(count) custom words"
    }
}

// MARK: Shortcuts

private struct ShortcutsSettingsView: View {
    @ObservedObject var settings: PandiSettings
    @ObservedObject var coordinator: InspectionCoordinator
    let recording: ShortcutRecordingSession

    var body: some View {
        VStack(spacing: 16) {
            Text("Global").font(.title3.weight(.semibold))
            Grid(alignment: .center, horizontalSpacing: 12, verticalSpacing: 8) {
                ForEach(PandiCommand.allCases, id: \.self) { command in
                    GridRow {
                        Text(command.name).gridColumnAlignment(.trailing)
                        ShortcutRecorder(
                            id: command.rawValue,
                            combo: settings.shortcuts[command],
                            warning: warning(for: command),
                            recording: recording,
                            onRecord: { assign($0, to: command) }
                        )
                        .gridColumnAlignment(.leading)
                    }
                }
            }
            Divider()
            VStack(spacing: 4) {
                Text("Capture Text mode").font(.title3.weight(.semibold))
                Text("Toggles preferences while the Capture Text selection is showing.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Grid(alignment: .center, horizontalSpacing: 12, verticalSpacing: 8) {
                ForEach(CaptureModeOption.allCases) { option in
                    GridRow {
                        Text(option.title).gridColumnAlignment(.trailing)
                        ShortcutRecorder(
                            id: "mode." + option.rawValue,
                            combo: settings.captureModeKeys[option],
                            warning: nil,
                            recording: recording,
                            onRecord: { assign($0, to: option) }
                        )
                        .gridColumnAlignment(.leading)
                    }
                }
            }
            HStack {
                Text("Shift–Command–3, 4, and 5 stay reserved for macOS screenshots.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Restore Defaults") { restoreDefaults() }
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 600)
    }

    private func warning(for command: PandiCommand) -> String? {
        guard settings.shortcuts[command] != nil, !settings.isRecordingShortcut else { return nil }
        switch coordinator.shortcutState(for: command) {
        case .registered, .notRegistered: return nil
        case .conflict: return "Another app already uses these keys."
        case let .failed(status): return "Could not register (OSStatus \(status))."
        }
    }

    /// Returns a message when the keys cannot be used.
    private func assign(_ combo: KeyCombo?, to command: PandiCommand) -> String? {
        guard let combo else {
            settings.shortcuts[command] = nil
            return nil
        }
        if combo.isReservedBySystem { return "Shift–Command–3, 4, and 5 are macOS screenshot shortcuts." }
        if let other = settings.shortcuts.first(where: { $0.value == combo && $0.key != command })?.key {
            return "Already used by \(other.name)."
        }
        if let option = settings.captureModeKeys.first(where: { $0.value == combo })?.key {
            return "Already used by the \(option.title) mode key."
        }
        settings.shortcuts[command] = combo
        return nil
    }

    private func assign(_ combo: KeyCombo?, to option: CaptureModeOption) -> String? {
        guard let combo else {
            settings.captureModeKeys[option] = nil
            return nil
        }
        if let other = settings.captureModeKeys.first(where: { $0.value == combo && $0.key != option })?.key {
            return "Already used by \(other.title)."
        }
        // A global hot key would take the keys before the selection sees them.
        if let command = settings.shortcuts.first(where: { $0.value == combo })?.key {
            return "Already used by \(command.name)."
        }
        settings.captureModeKeys[option] = combo
        return nil
    }

    private func restoreDefaults() {
        recording.stop()
        var shortcuts: [PandiCommand: KeyCombo] = [:]
        for command in PandiCommand.allCases { shortcuts[command] = command.defaultCombo }
        settings.shortcuts = shortcuts
        var modeKeys: [CaptureModeOption: KeyCombo] = [:]
        for option in CaptureModeOption.allCases { modeKeys[option] = option.defaultCombo }
        settings.captureModeKeys = modeKeys
    }
}

/// Listens for the next key press for one recorder at a time. While it
/// listens, global hot keys are paused so the keys reach the recorder.
@MainActor
final class ShortcutRecordingSession: ObservableObject {
    @Published private(set) var activeID: String?
    private var monitor: Any?
    private let settings: PandiSettings

    init(settings: PandiSettings) {
        self.settings = settings
    }

    func start(id: String, onKey: @escaping @MainActor (NSEvent) -> Void) {
        stop()
        activeID = id
        settings.isRecordingShortcut = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { onKey(event) }
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        activeID = nil
        settings.isRecordingShortcut = false
    }
}

private struct ShortcutRecorder: View {
    let id: String
    let combo: KeyCombo?
    let warning: String?
    @ObservedObject var recording: ShortcutRecordingSession
    let onRecord: (KeyCombo?) -> String?
    @State private var message: String?

    private var isRecording: Bool { recording.activeID == id }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 0) {
                Button(action: toggleRecording) {
                    Text(title)
                        .foregroundStyle(combo == nil && !isRecording ? .secondary : .primary)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                if combo != nil, !isRecording {
                    Button {
                        message = nil
                        _ = onRecord(nil)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Remove shortcut")
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 210, height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isRecording ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: isRecording ? 2 : 1)
            )
            .contentShape(Rectangle())
            if let text = message ?? warning {
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(width: 210, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(combo?.label ?? "No shortcut")
    }

    private var title: String {
        if isRecording { return "Type Shortcut…" }
        return combo?.symbols ?? "Record Shortcut"
    }

    private func toggleRecording() {
        if isRecording {
            recording.stop()
            return
        }
        message = nil
        recording.start(id: id) { event in
            handle(event)
        }
    }

    private func handle(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.keyCode == 53 {
            recording.stop()
            return
        }
        if modifiers.isEmpty, event.keyCode == 51 || event.keyCode == 117 {
            recording.stop()
            message = nil
            _ = onRecord(nil)
            return
        }
        guard let combo = KeyCombo(event: event) else {
            message = "Use Command, Option, or Control with a key."
            return
        }
        recording.stop()
        message = onRecord(combo)
    }
}
