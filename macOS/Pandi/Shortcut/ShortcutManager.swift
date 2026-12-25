import Carbon.HIToolbox
import Foundation

enum PandiCommand: String, CaseIterable, Codable, Sendable {
    /// Option–Space: AX/OCR perception at the pointer, shown as a learning card.
    case learnUnderCursor
    /// Shift–Command–1: learn the native highlighted text, or drag a region.
    case learnSelection
    /// Shift–Command–2: drag a rectangle, copy its text, and record the
    /// result in the inspector (the always-available Text Sniper / Target Mode).
    case captureText
    /// Show a learning card for the clipboard's text. No capture.
    case learnClipboard
    /// Capture Text again on the most recently selected region, without
    /// dragging.
    case captureLastSelection
    /// Capture Text with its lines joined into one paragraph.
    case captureWithoutLineBreaks
    /// Capture Text keeping the recognized line breaks.
    case captureWithLineBreaks
    /// Capture Text and read the text aloud.
    case captureWithSpeech
    /// Drag a rectangle and copy the payload of a QR code or barcode in it.
    case readBarcode
    case stopSpeaking
    case toggleAdditiveClipboard
    case clearAdditiveClipboard
    /// Open the screen-region drag flow without checking native text first.
    case learnScreenRegion

    /// The menu title; commands that start a selection end with an ellipsis.
    var title: String {
        switch self {
        case .learnUnderCursor: return "Learn Under Cursor"
        case .learnSelection: return "Learn Highlighted Text…"
        case .captureText: return "Capture Text…"
        case .learnClipboard: return "Learn Clipboard"
        case .captureLastSelection: return "Capture Last Selection"
        case .captureWithoutLineBreaks: return "Capture Without Line Breaks…"
        case .captureWithLineBreaks: return "Capture With Line Breaks…"
        case .captureWithSpeech: return "Capture With Text to Speech…"
        case .readBarcode: return "Read QR/Bar Code…"
        case .stopSpeaking: return "Stop Speaking"
        case .toggleAdditiveClipboard: return "Toggle Additive Clipboard"
        case .clearAdditiveClipboard: return "Clear Additive Clipboard History"
        case .learnScreenRegion: return "Learn Screen Region…"
        }
    }

    /// The title without a trailing ellipsis, for settings rows.
    var name: String {
        title.hasSuffix("…") ? String(title.dropLast()) : title
    }

    /// Stable Carbon hot-key identifier; new commands are appended.
    var hotKeyIdentifier: UInt32 {
        UInt32(Self.allCases.firstIndex(of: self)! + 1)
    }

    var defaultCombo: KeyCombo? {
        switch self {
        case .learnUnderCursor:
            return .optionSpace
        case .learnSelection:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_1), modifiers: UInt32(cmdKey | shiftKey), key: "1")
        case .captureText:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_2), modifiers: UInt32(cmdKey | shiftKey), key: "2")
        case .captureWithSpeech:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_2), modifiers: UInt32(cmdKey | shiftKey | optionKey), key: "2")
        default:
            return nil
        }
    }
}

struct ShortcutDefinition: Sendable {
    let command: PandiCommand
    let combo: KeyCombo

    var label: String { combo.label }
    var keyCode: UInt32 { combo.keyCode }
    var modifiers: UInt32 { combo.modifiers }
    var identifier: UInt32 { command.hotKeyIdentifier }

    /// Shift–Command–3/4/5 are macOS screenshot shortcuts and must stay free.
    static let defaults: [ShortcutDefinition] = PandiCommand.allCases.compactMap { command in
        command.defaultCombo.map { ShortcutDefinition(command: command, combo: $0) }
    }

    /// One definition per command that has keys, in menu order.
    static func definitions(from combos: [PandiCommand: KeyCombo]) -> [ShortcutDefinition] {
        PandiCommand.allCases.compactMap { command in
            combos[command].map { ShortcutDefinition(command: command, combo: $0) }
        }
    }
}

/// Earlier builds offered three fixed keys for Learn Under Cursor. The stored
/// choice is read once and becomes that command's recorded shortcut.
enum LegacyLearnUnderCursorShortcut: String {
    case optionSpace
    case controlOptionSpace
    case shiftOptionSpace

    var combo: KeyCombo {
        switch self {
        case .optionSpace: return .optionSpace
        case .controlOptionSpace: return .controlOptionSpace
        case .shiftOptionSpace: return .shiftOptionSpace
        }
    }
}

@MainActor
final class ShortcutManager {
    private var shortcuts: [PandiCommand: GlobalShortcut] = [:]
    private let handler: @MainActor (PandiCommand) -> Void

    private(set) var states: [PandiCommand: ShortcutRegistrationState] = [:]

    init(
        definitions: [ShortcutDefinition] = ShortcutDefinition.defaults,
        handler: @escaping @MainActor (PandiCommand) -> Void
    ) {
        self.handler = handler
        load(definitions)
    }

    /// Replaces every hot key: the old ones are released first, and the
    /// returned states report whether each new one could be registered.
    /// With `register` false the keys wait for the next `start()`.
    @discardableResult
    func apply(_ definitions: [ShortcutDefinition], register: Bool = true) -> [PandiCommand: ShortcutRegistrationState] {
        stop()
        load(definitions)
        return register ? start() : states
    }

    private func load(_ definitions: [ShortcutDefinition]) {
        shortcuts = [:]
        states = [:]
        for definition in definitions {
            shortcuts[definition.command] = makeShortcut(for: definition)
            states[definition.command] = .notRegistered
        }
    }

    private func makeShortcut(for definition: ShortcutDefinition) -> GlobalShortcut {
        GlobalShortcut(
            callback: { [handler] in
                DispatchQueue.main.async {
                    handler(definition.command)
                }
            },
            keyCode: definition.keyCode,
            modifiers: definition.modifiers,
            identifier: definition.identifier
        )
    }

    @discardableResult
    func start() -> [PandiCommand: ShortcutRegistrationState] {
        for (command, shortcut) in shortcuts {
            states[command] = shortcut.start()
        }
        return states
    }

    func stop() {
        for shortcut in shortcuts.values {
            shortcut.stop()
        }
        for command in shortcuts.keys {
            states[command] = .notRegistered
        }
    }

    func state(for command: PandiCommand) -> ShortcutRegistrationState {
        states[command] ?? .notRegistered
    }
}
