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

    var title: String {
        switch self {
        case .learnUnderCursor: return "Learn Under Cursor"
        case .learnSelection: return "Learn Selection…"
        case .captureText: return "Capture Text…"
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
}

@MainActor
final class ShortcutManager {
    private var shortcuts: [PandiCommand: GlobalShortcut] = [:]

    private(set) var states: [PandiCommand: ShortcutRegistrationState] = [:]

    init(
        definitions: [ShortcutDefinition] = ShortcutDefinition.defaults,
        handler: @escaping @MainActor (PandiCommand) -> Void
    ) {
        for definition in definitions {
            let shortcut = GlobalShortcut(
                callback: { [handler] in
                    DispatchQueue.main.async {
                        handler(definition.command)
                    }
                },
                keyCode: definition.keyCode,
                modifiers: definition.modifiers,
                identifier: definition.identifier
            )
            shortcuts[definition.command] = shortcut
            states[definition.command] = .notRegistered
        }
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
