import Foundation

/// A single thing Just Say can do, produced by the command grammar today and by
/// the local planner in Phase 2. Keep this vocabulary small: every new case is
/// one more thing the safety policy must reason about.
public enum Command: Equatable, Sendable, Codable {
    case showNumbers
    case hideNumbers
    case click(ElementTarget)
    case doubleClick(ElementTarget)
    case rightClick(ElementTarget)
    case scroll(ScrollDirection, amount: Int)
    case openApp(String)
    case type(String)
    case press(KeyChord)
    /// Arranges the front window.
    case window(WindowAction)
    case stop

    /// A short, human-readable description used in confirmations and the action log.
    public var summary: String {
        switch self {
        case .showNumbers: return "Show numbers"
        case .hideNumbers: return "Hide numbers"
        case .click(let target): return "Click \(target)"
        case .doubleClick(let target): return "Double-click \(target)"
        case .rightClick(let target): return "Right-click \(target)"
        case .scroll(let direction, let amount): return "Scroll \(direction.rawValue) \(amount)"
        case .openApp(let name): return "Open \(name)"
        case .type(let text): return "Type “\(text)”"
        case .press(let chord): return "Press \(chord)"
        case .window(let action): return action.summary
        case .stop: return "Stop"
        }
    }

    /// The on-screen element this command acts on, if any.
    public var target: ElementTarget? {
        switch self {
        case .click(let target), .doubleClick(let target), .rightClick(let target):
            return target
        default:
            return nil
        }
    }
}

/// How a spoken command names an on-screen element.
public enum ElementTarget: Equatable, Sendable, Codable, CustomStringConvertible {
    /// A number shown by the overlay ("click 12").
    case number(Int)
    /// A visible label ("click Send").
    case label(String)

    public var description: String {
        switch self {
        case .number(let number): return "#\(number)"
        case .label(let label): return "“\(label)”"
        }
    }
}

/// Things Just Say can do to the front window.
public enum WindowAction: String, Equatable, Sendable, Codable, CaseIterable {
    /// Fill the screen, keeping the menu bar and Dock visible.
    case maximize
    case minimize
    /// Toggle macOS full screen.
    case fullScreen = "full-screen"
    case leftHalf = "left-half"
    case rightHalf = "right-half"
    case center

    public var summary: String {
        switch self {
        case .maximize: return "Maximize window"
        case .minimize: return "Minimize window"
        case .fullScreen: return "Toggle full screen"
        case .leftHalf: return "Move window to the left half"
        case .rightHalf: return "Move window to the right half"
        case .center: return "Center window"
        }
    }
}

public enum ScrollDirection: String, Equatable, Sendable, Codable, CaseIterable {
    case up, down, left, right
}

/// A key plus modifiers, e.g. ⌘⇧T. Key names are normalized by `KeyChord.normalizedKey(_:)`.
public struct KeyChord: Equatable, Hashable, Sendable, Codable, CustomStringConvertible {
    public enum Modifier: String, Equatable, Hashable, Sendable, Codable, CaseIterable {
        case control, option, shift, command, function

        var symbol: String {
            switch self {
            case .control: return "⌃"
            case .option: return "⌥"
            case .shift: return "⇧"
            case .command: return "⌘"
            case .function: return "fn "
            }
        }
    }

    /// Modifiers in canonical macOS display order (⌃⌥⇧⌘).
    public let modifiers: [Modifier]
    /// A normalized key name such as "c", "return", "escape" or "f5".
    public let key: String

    public init(modifiers: some Sequence<Modifier>, key: String) {
        let set = Set(modifiers)
        self.modifiers = Modifier.allCases.filter { set.contains($0) }
        self.key = key
    }

    public var description: String {
        let symbols = modifiers.map(\.symbol).joined()
        let keyName = key.count == 1 ? key.uppercased() : key.capitalized
        return symbols + keyName
    }

    public func has(_ modifier: Modifier) -> Bool { modifiers.contains(modifier) }

    /// Every key name the executor knows how to press.
    public static let knownKeys: Set<String> = {
        var keys: Set<String> = [
            "return", "escape", "tab", "space", "delete", "forwarddelete",
            "up", "down", "left", "right", "home", "end", "pageup", "pagedown",
            "-", "=", "[", "]", ";", "'", ",", ".", "/", "\\", "`",
        ]
        for scalar in UnicodeScalar("a").value...UnicodeScalar("z").value {
            keys.insert(String(UnicodeScalar(scalar)!))
        }
        for digit in 0...9 { keys.insert(String(digit)) }
        for number in 1...12 { keys.insert("f\(number)") }
        return keys
    }()
}
