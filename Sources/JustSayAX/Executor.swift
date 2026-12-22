import AppKit
import ApplicationServices
import Carbon.HIToolbox
import JustSayCore

public struct ExecutionError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Performs commands on the Mac. Prefers semantic actions (open app, AXPress) over
/// synthetic input, and synthetic input over raw coordinates.
///
/// The executor does no safety checks of its own: callers must pass every command
/// through `RiskPolicy` first.
@MainActor
public enum Executor {

    public enum ClickKind: Sendable { case single, double, right }

    /// Clicks a numbered element from a snapshot.
    public static func click(_ info: UIElementInfo, in snapshot: ScreenSnapshot, kind: ClickKind) throws {
        guard !info.frame.isEmpty else { throw ExecutionError("That element has no place on screen to click.") }
        let center = CGPoint(x: info.frame.midX, y: info.frame.midY)
        let reference = snapshot.reference(for: info.id)

        switch kind {
        case .single:
            if let reference, info.role != "AXTextField", info.role != "AXTextArea",
               reference.actionNames.contains(kAXPressAction),
               reference.perform(kAXPressAction) == .success {
                return
            }
            if let reference, info.role == "AXTextField" || info.role == "AXTextArea" {
                reference.set(kAXFocusedAttribute, to: kCFBooleanTrue)
            }
            try postClick(at: center, button: .left, count: 1)
        case .double:
            try postClick(at: center, button: .left, count: 2)
        case .right:
            if let reference, reference.actionNames.contains(kAXShowMenuAction),
               reference.perform(kAXShowMenuAction) == .success {
                return
            }
            try postClick(at: center, button: .right, count: 1)
        }
    }

    /// Scrolls the window under `point`, or the frontmost window's center.
    public static func scroll(_ direction: ScrollDirection, amount: Int, at point: CGPoint?) throws {
        try requirePostEvents()
        let lines = Int32(clamping: amount * 3)
        let (vertical, horizontal): (Int32, Int32) = switch direction {
        case .up: (lines, 0)
        case .down: (-lines, 0)
        case .left: (0, lines)
        case .right: (0, -lines)
        }
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                                  wheel1: vertical, wheel2: horizontal, wheel3: 0) else {
            throw ExecutionError("Couldn’t create a scroll event.")
        }
        if let point { event.location = point }
        event.flags = []
        event.post(tap: .cghidEventTap)
    }

    /// Types text into whatever has keyboard focus.
    public static func type(_ text: String) throws {
        try requirePostEvents()
        let units = Array(text.utf16)
        var index = 0
        while index < units.count {
            let chunk = Array(units[index..<min(index + 16, units.count)])
            for keyDown in [true, false] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: keyDown) else {
                    throw ExecutionError("Couldn’t create a keyboard event.")
                }
                event.flags = []
                chunk.withUnsafeBufferPointer { buffer in
                    event.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
                }
                event.post(tap: .cghidEventTap)
            }
            index += 16
        }
    }

    /// Presses a key chord such as ⌘⇧T.
    public static func press(_ chord: KeyChord) throws {
        try requirePostEvents()
        guard let keyCode = KeyCodes.code(for: chord.key) else {
            throw ExecutionError("Just Say doesn’t know the key “\(chord.key)” yet.")
        }
        var flags: CGEventFlags = []
        if chord.has(.command) { flags.insert(.maskCommand) }
        if chord.has(.shift) { flags.insert(.maskShift) }
        if chord.has(.option) { flags.insert(.maskAlternate) }
        if chord.has(.control) { flags.insert(.maskControl) }
        if chord.has(.function) { flags.insert(.maskSecondaryFn) }

        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: keyDown) else {
                throw ExecutionError("Couldn’t create a keyboard event.")
            }
            event.flags = flags
            event.post(tap: .cghidEventTap)
        }
    }

    /// Opens or switches to an app by spoken name. Returns the app's display name.
    @discardableResult
    public static func openApp(named spokenName: String) throws -> String {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let installed = AppCatalog.installedApps()

        var names = running.compactMap(\.localizedName)
        names.append(contentsOf: installed.keys)
        guard let name = ElementMatcher.bestName(for: spokenName, among: Array(Set(names))) else {
            throw ExecutionError("Couldn’t find an app called “\(spokenName)”.")
        }

        if let app = running.first(where: { $0.localizedName == name }) {
            app.unhide()
            app.activate()
            return name
        }
        guard let url = installed[name] else {
            throw ExecutionError("Couldn’t find an app called “\(spokenName)”.")
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        return name
    }

    // MARK: - Synthetic mouse input

    private static func postClick(at point: CGPoint, button: CGMouseButton, count: Int) throws {
        try requirePostEvents()
        let (down, up): (CGEventType, CGEventType) = button == .right
            ? (.rightMouseDown, .rightMouseUp)
            : (.leftMouseDown, .leftMouseUp)

        if let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: button) {
            move.flags = []
            move.post(tap: .cghidEventTap)
        }
        for clickNumber in 1...max(1, count) {
            for type in [down, up] {
                guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button) else {
                    throw ExecutionError("Couldn’t create a mouse event.")
                }
                event.setIntegerValueField(.mouseEventClickState, value: Int64(clickNumber))
                // Never inherit keys the user is still holding: ⌃-click is a right-click.
                event.flags = []
                event.post(tap: .cghidEventTap)
            }
        }
    }

    /// True while ⌃, ⌥, ⇧ or ⌘ is physically held. Spoken commands wait for this to clear,
    /// because people let go of a three-key shortcut unevenly.
    public static var modifierKeysHeld: Bool {
        let held = CGEventSource.flagsState(.combinedSessionState)
        return !held.intersection([.maskControl, .maskAlternate, .maskShift, .maskCommand]).isEmpty
    }

    private static func requirePostEvents() throws {
        guard Permissions.canControlInput else {
            throw ExecutionError("Just Say needs permission to control your Mac. Open Permissions from the menu bar.")
        }
    }
}

/// Finds installed apps by name.
public enum AppCatalog {
    /// Names of installed and running apps, for speech-recognition vocabulary.
    @MainActor
    public static func names() -> [String] {
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.localizedName)
        return running + installedApps().keys.sorted()
    }

    static func installedApps() -> [String: URL] {
        let fileManager = FileManager.default
        var directories = [
            "/Applications", "/Applications/Utilities",
            "/System/Applications", "/System/Applications/Utilities",
        ].map { URL(fileURLWithPath: $0) }
        directories.append(fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Applications"))

        var apps: [String: URL] = [:]
        for directory in directories {
            guard let contents = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { continue }
            for url in contents where url.pathExtension == "app" {
                let name = url.deletingPathExtension().lastPathComponent
                if apps[name] == nil { apps[name] = url }
            }
        }
        return apps
    }
}

/// Virtual key codes for the key names `KeyChord` uses (US ANSI layout positions).
enum KeyCodes {
    static func code(for key: String) -> CGKeyCode? {
        table[key].map { CGKeyCode($0) }
    }

    private static let table: [String: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
        "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J,
        "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O,
        "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
        "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y,
        "z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
        "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
        ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period,
        "/": kVK_ANSI_Slash, "\\": kVK_ANSI_Backslash, "`": kVK_ANSI_Grave,
        "return": kVK_Return, "escape": kVK_Escape, "tab": kVK_Tab, "space": kVK_Space,
        "delete": kVK_Delete, "forwarddelete": kVK_ForwardDelete,
        "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow,
        "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
        "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5, "f6": kVK_F6,
        "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10, "f11": kVK_F11, "f12": kVK_F12,
    ]
}
