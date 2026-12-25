import AppKit
import Carbon.HIToolbox

/// A key plus Carbon modifier flags: the unit Pandi stores for global hot keys
/// and for the keys that toggle options while Capture Text is selecting.
/// `key` is the key's printed name, captured when the shortcut is recorded so
/// menus and settings can show it without a keyboard-layout lookup.
struct KeyCombo: Codable, Hashable, Sendable {
    let keyCode: UInt32
    let modifiers: UInt32
    let key: String

    init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    /// Two combos are the same shortcut when key and modifiers match; the
    /// printed name depends on the layout it was recorded with.
    static func == (lhs: KeyCombo, rhs: KeyCombo) -> Bool {
        lhs.keyCode == rhs.keyCode && lhs.modifiers == rhs.modifiers
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(keyCode)
        hasher.combine(modifiers)
    }

    /// A recordable combo from a key press, or nil for a bare key. A shortcut
    /// needs Command, Control, or Option (Shift alone would block typing);
    /// function keys may stand alone.
    init?(event: NSEvent) {
        let keyCode = UInt32(event.keyCode)
        let modifiers = Self.carbonModifiers(from: event.modifierFlags)
        let isFunctionKey = Self.functionKeyNames[keyCode] != nil
        let hasRequiredModifier = modifiers & UInt32(cmdKey | controlKey | optionKey) != 0
        guard hasRequiredModifier || isFunctionKey else { return nil }
        let printed = Self.specialKeyNames[keyCode]
            ?? event.characters(byApplyingModifiers: [])?.uppercased()
            ?? event.charactersIgnoringModifiers?.uppercased()
            ?? ""
        guard !printed.isEmpty else { return nil }
        self.init(keyCode: keyCode, modifiers: modifiers, key: printed)
    }

    func matches(_ event: NSEvent) -> Bool {
        UInt32(event.keyCode) == keyCode && Self.carbonModifiers(from: event.modifierFlags) == modifiers
    }

    /// Shift–Command–3/4/5 belong to macOS screenshots.
    var isReservedBySystem: Bool {
        modifiers == UInt32(cmdKey | shiftKey) &&
            [kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5].map(UInt32.init).contains(keyCode)
    }

    /// Compact form for recorders and menus, for example ⌥⇧⌘2.
    var symbols: String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result + (Self.symbolNames[keyCode] ?? key)
    }

    /// Spelled-out form for status text, for example Shift–Command–2.
    var label: String {
        var parts: [String] = []
        if modifiers & UInt32(controlKey) != 0 { parts.append("Control") }
        if modifiers & UInt32(optionKey) != 0 { parts.append("Option") }
        if modifiers & UInt32(shiftKey) != 0 { parts.append("Shift") }
        if modifiers & UInt32(cmdKey) != 0 { parts.append("Command") }
        parts.append(key)
        return parts.joined(separator: "–")
    }

    var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        return flags
    }

    /// The key equivalent a menu item uses to display this combo.
    var menuKeyEquivalent: String {
        if let scalar = Self.menuFunctionKeys[keyCode].flatMap({ Unicode.Scalar(UInt32($0)) }) {
            return String(Character(scalar))
        }
        if keyCode == UInt32(kVK_Space) { return " " }
        return key.count == 1 ? key.lowercased() : ""
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        return modifiers
    }

    private static let functionKeyNames: [UInt32: String] = [
        UInt32(kVK_F1): "F1", UInt32(kVK_F2): "F2", UInt32(kVK_F3): "F3", UInt32(kVK_F4): "F4",
        UInt32(kVK_F5): "F5", UInt32(kVK_F6): "F6", UInt32(kVK_F7): "F7", UInt32(kVK_F8): "F8",
        UInt32(kVK_F9): "F9", UInt32(kVK_F10): "F10", UInt32(kVK_F11): "F11", UInt32(kVK_F12): "F12",
        UInt32(kVK_F13): "F13", UInt32(kVK_F14): "F14", UInt32(kVK_F15): "F15", UInt32(kVK_F16): "F16",
        UInt32(kVK_F17): "F17", UInt32(kVK_F18): "F18", UInt32(kVK_F19): "F19"
    ]

    private static let specialKeyNames: [UInt32: String] = functionKeyNames.merging([
        UInt32(kVK_Space): "Space",
        UInt32(kVK_Return): "Return",
        UInt32(kVK_Tab): "Tab",
        UInt32(kVK_Delete): "Delete",
        UInt32(kVK_ForwardDelete): "Forward Delete",
        UInt32(kVK_Escape): "Escape",
        UInt32(kVK_LeftArrow): "Left Arrow",
        UInt32(kVK_RightArrow): "Right Arrow",
        UInt32(kVK_UpArrow): "Up Arrow",
        UInt32(kVK_DownArrow): "Down Arrow",
        UInt32(kVK_Home): "Home",
        UInt32(kVK_End): "End",
        UInt32(kVK_PageUp): "Page Up",
        UInt32(kVK_PageDown): "Page Down"
    ]) { function, _ in function }

    private static let symbolNames: [UInt32: String] = [
        UInt32(kVK_Space): "Space",
        UInt32(kVK_Return): "↩",
        UInt32(kVK_Tab): "⇥",
        UInt32(kVK_Delete): "⌫",
        UInt32(kVK_ForwardDelete): "⌦",
        UInt32(kVK_Escape): "⎋",
        UInt32(kVK_LeftArrow): "←",
        UInt32(kVK_RightArrow): "→",
        UInt32(kVK_UpArrow): "↑",
        UInt32(kVK_DownArrow): "↓",
        UInt32(kVK_Home): "↖",
        UInt32(kVK_End): "↘",
        UInt32(kVK_PageUp): "⇞",
        UInt32(kVK_PageDown): "⇟"
    ]

    private static let menuFunctionKeys: [UInt32: Int] = [
        UInt32(kVK_Return): 0x0D,
        UInt32(kVK_Tab): 0x09,
        UInt32(kVK_Delete): 0x08,
        UInt32(kVK_ForwardDelete): NSDeleteFunctionKey,
        UInt32(kVK_LeftArrow): NSLeftArrowFunctionKey,
        UInt32(kVK_RightArrow): NSRightArrowFunctionKey,
        UInt32(kVK_UpArrow): NSUpArrowFunctionKey,
        UInt32(kVK_DownArrow): NSDownArrowFunctionKey,
        UInt32(kVK_Home): NSHomeFunctionKey,
        UInt32(kVK_End): NSEndFunctionKey,
        UInt32(kVK_PageUp): NSPageUpFunctionKey,
        UInt32(kVK_PageDown): NSPageDownFunctionKey,
        UInt32(kVK_F1): NSF1FunctionKey, UInt32(kVK_F2): NSF2FunctionKey, UInt32(kVK_F3): NSF3FunctionKey,
        UInt32(kVK_F4): NSF4FunctionKey, UInt32(kVK_F5): NSF5FunctionKey, UInt32(kVK_F6): NSF6FunctionKey,
        UInt32(kVK_F7): NSF7FunctionKey, UInt32(kVK_F8): NSF8FunctionKey, UInt32(kVK_F9): NSF9FunctionKey,
        UInt32(kVK_F10): NSF10FunctionKey, UInt32(kVK_F11): NSF11FunctionKey, UInt32(kVK_F12): NSF12FunctionKey,
        UInt32(kVK_F13): NSF13FunctionKey, UInt32(kVK_F14): NSF14FunctionKey, UInt32(kVK_F15): NSF15FunctionKey,
        UInt32(kVK_F16): NSF16FunctionKey, UInt32(kVK_F17): NSF17FunctionKey, UInt32(kVK_F18): NSF18FunctionKey,
        UInt32(kVK_F19): NSF19FunctionKey
    ]

    // MARK: Defaults

    static let optionSpace = KeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey), key: "Space")
    static let controlOptionSpace = KeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey), key: "Space")
    static let shiftOptionSpace = KeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(shiftKey | optionKey), key: "Space")
}

/// Options that Capture Text uses by default and that keys can flip while
/// its selection overlay is showing.
enum CaptureModeOption: String, CaseIterable, Codable, Identifiable, Sendable {
    case keepLineBreaks
    case additiveClipboard
    case textToSpeech

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keepLineBreaks: return "Keep Line Breaks"
        case .additiveClipboard: return "Additive Clipboard"
        case .textToSpeech: return "Text to Speech"
        }
    }

    var defaultCombo: KeyCombo {
        switch self {
        case .keepLineBreaks: return KeyCombo(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(cmdKey), key: "L")
        case .additiveClipboard: return KeyCombo(keyCode: UInt32(kVK_ANSI_H), modifiers: UInt32(cmdKey), key: "H")
        case .textToSpeech: return KeyCombo(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(cmdKey), key: "S")
        }
    }
}
