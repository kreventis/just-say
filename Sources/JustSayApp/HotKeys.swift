import Carbon.HIToolbox

/// System-wide shortcuts through Carbon's `RegisterEventHotKey`.
///
/// This API reports both key-down and key-up (which hold-to-talk needs) and, unlike an
/// event tap, needs no Input Monitoring permission.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    struct Shortcut {
        let keyCode: Int
        let modifiers: Int
    }

    private var handlers: [UInt32: (_ pressed: Bool) -> Void] = [:]
    private var references: [UInt32: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 1
    private var isInstalled = false
    private static let signature: OSType = 0x6A_73_61_79 // "jsay"

    /// Registers a shortcut. Returns false if another app already owns it.
    @discardableResult
    func register(_ shortcut: Shortcut, handler: @escaping (_ pressed: Bool) -> Void) -> Bool {
        installIfNeeded()
        let id = nextID
        nextID += 1

        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(shortcut.modifiers),
                                         EventHotKeyID(signature: Self.signature, id: id),
                                         GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else { return false }
        references[id] = reference
        handlers[id] = handler
        return true
    }

    fileprivate func dispatch(id: UInt32, pressed: Bool) {
        handlers[id]?(pressed)
    }

    private func installIfNeeded() {
        guard !isInstalled else { return }
        isInstalled = true
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(GetApplicationEventTarget(), hotKeyEventHandler, types.count, &types, nil, nil)
    }
}

private func hotKeyEventHandler(_ next: EventHandlerCallRef?, _ event: EventRef?,
                                _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                   nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
    guard status == noErr else { return status }
    let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
    let id = hotKeyID.id
    // Carbon delivers hot key events on the main thread.
    MainActor.assumeIsolated {
        HotKeyCenter.shared.dispatch(id: id, pressed: pressed)
    }
    return noErr
}

extension HotKeyCenter.Shortcut {
    /// ⌃⌥Space — open the command bar (and, from the next release, hold to talk).
    static let commandBar = Self(keyCode: kVK_Space, modifiers: controlKey | optionKey)
    /// ⌃⌥N — show or hide numbers.
    static let numbers = Self(keyCode: kVK_ANSI_N, modifiers: controlKey | optionKey)
    /// ⌃⌥Esc — stop everything and pause.
    static let panic = Self(keyCode: kVK_Escape, modifiers: controlKey | optionKey)
}
