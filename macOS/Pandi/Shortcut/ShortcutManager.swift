import Carbon.HIToolbox
import Foundation

enum PandiCommand: String, CaseIterable, Codable, Sendable {
    /// Option–Space: AX/OCR perception at the pointer, shown as a learning card.
    case learnUnderCursor
    /// Shift–Command–1: drag a rectangle, then show a learning card for it.
    case learnSelection
    /// Shift–Command–2: drag a rectangle, copy its text, and record the
    /// result in the inspector (the always-available Text Sniper / Target Mode).
    case captureText
    /// Menu only: show a learning card for the clipboard's text. No capture.
    case learnClipboard

    var title: String {
        switch self {
        case .learnUnderCursor: return "Learn Under Cursor"
        case .learnSelection: return "Learn Selection…"
        case .captureText: return "Capture Text…"
        case .learnClipboard: return "Learn Clipboard"
        }
    }
}

struct ShortcutDefinition: Sendable {
    let command: PandiCommand
    let label: String
    let keyCode: UInt32
    let modifiers: UInt32
    let identifier: UInt32

    /// Shift–Command–3/4/5 are macOS screenshot shortcuts and must stay free.
    static let defaults: [ShortcutDefinition] = [
        ShortcutDefinition(
            command: .learnUnderCursor,
            label: "Option–Space",
            keyCode: UInt32(kVK_Space),
            modifiers: UInt32(optionKey),
            identifier: 1
        ),
        ShortcutDefinition(
            command: .learnSelection,
            label: "Shift–Command–1",
            keyCode: UInt32(kVK_ANSI_1),
            modifiers: UInt32(cmdKey | shiftKey),
            identifier: 2
        ),
        ShortcutDefinition(
            command: .captureText,
            label: "Shift–Command–2",
            keyCode: UInt32(kVK_ANSI_2),
            modifiers: UInt32(cmdKey | shiftKey),
            identifier: 3
        )
    ]

    /// The defaults with Learn Under Cursor on the user's chosen keys.
    static func definitions(learnUnderCursor: LearnUnderCursorShortcut) -> [ShortcutDefinition] {
        defaults.map { $0.command == .learnUnderCursor ? learnUnderCursor.definition : $0 }
    }
}

/// Key choices for Learn Under Cursor. Option–Space is also the default
/// shortcut of ChatGPT, Raycast, and Alfred, and Carbon hot keys do not report
/// a conflict with another app, so it can be moved. Control–Space is not
/// offered: it switches input sources, which Chinese learners rely on.
enum LearnUnderCursorShortcut: String, CaseIterable, Identifiable, Sendable {
    case optionSpace
    case controlOptionSpace
    case shiftOptionSpace

    var id: String { rawValue }

    var label: String {
        switch self {
        case .optionSpace: return "Option–Space"
        case .controlOptionSpace: return "Control–Option–Space"
        case .shiftOptionSpace: return "Shift–Option–Space"
        }
    }

    var carbonModifiers: UInt32 {
        switch self {
        case .optionSpace: return UInt32(optionKey)
        case .controlOptionSpace: return UInt32(controlKey | optionKey)
        case .shiftOptionSpace: return UInt32(shiftKey | optionKey)
        }
    }

    var definition: ShortcutDefinition {
        ShortcutDefinition(
            command: .learnUnderCursor,
            label: label,
            keyCode: UInt32(kVK_Space),
            modifiers: carbonModifiers,
            identifier: 1
        )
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
        for definition in definitions {
            shortcuts[definition.command] = makeShortcut(for: definition)
            states[definition.command] = .notRegistered
        }
    }

    /// Moves a command to new keys: the old hot key is released first, and
    /// the returned state reports whether the new one could be registered.
    @discardableResult
    func replace(with definition: ShortcutDefinition) -> ShortcutRegistrationState {
        shortcuts[definition.command]?.stop()
        let shortcut = makeShortcut(for: definition)
        shortcuts[definition.command] = shortcut
        let state = shortcut.start()
        states[definition.command] = state
        return state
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
