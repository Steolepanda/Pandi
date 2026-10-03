import Carbon.HIToolbox

enum ShortcutRegistrationState: Equatable {
    case notRegistered
    case registered
    case conflict
    case failed(OSStatus)

    static func fromRegistrationStatus(_ status: OSStatus) -> ShortcutRegistrationState {
        if status == noErr { return .registered }
        if status == eventHotKeyExistsErr { return .conflict }
        return .failed(status)
    }

    var message: String {
        switch self {
        case .notRegistered:
            return "not registered"
        case .registered:
            return "registered"
        case .conflict:
            return "conflict — already registered"
        case let .failed(status):
            return "failed — OSStatus \(status)"
        }
    }
}

final class GlobalShortcut {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private let callback: () -> Void
    private let keyCode: UInt32
    private let modifiers: UInt32
    private let identifier: UInt32
    private(set) var state: ShortcutRegistrationState = .notRegistered

    init(
        callback: @escaping () -> Void,
        keyCode: UInt32 = UInt32(kVK_Space),
        modifiers: UInt32 = UInt32(optionKey),
        identifier: UInt32 = 1
    ) {
        self.callback = callback
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.identifier = identifier
    }

    @discardableResult
    func start() -> ShortcutRegistrationState {
        stop()
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let userData else { return OSStatus(eventNotHandledErr) }
                let shortcut = Unmanaged<GlobalShortcut>.fromOpaque(userData).takeUnretainedValue()
                var pressedID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &pressedID
                )
                guard status == noErr, pressedID.id == shortcut.identifier else { return OSStatus(eventNotHandledErr) }
                shortcut.callback()
                return noErr
            },
            1,
            &eventType,
            userData,
            &eventHandler
        )
        guard installStatus == noErr else {
            eventHandler = nil
            state = .failed(installStatus)
            return state
        }

        let hotKeyID = EventHotKeyID(signature: OSType(0x50414E44), id: identifier)
        let registerStatus = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        state = ShortcutRegistrationState.fromRegistrationStatus(registerStatus)
        guard state == .registered else {
            if let eventHandler {
                RemoveEventHandler(eventHandler)
            }
            eventHandler = nil
            hotKeyRef = nil
            return state
        }
        return state
    }

    func stop() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
        hotKeyRef = nil
        eventHandler = nil
        state = .notRegistered
    }

    deinit {
        stop()
    }
}
