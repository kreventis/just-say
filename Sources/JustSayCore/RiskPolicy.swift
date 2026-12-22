import Foundation

/// How much harm an action could do if it went wrong. See ARCHITECTURE.md, "Safety".
public enum RiskTier: Int, Comparable, Sendable, Codable, CustomStringConvertible {
    /// Looks only: reading the screen, showing numbers.
    case read = 0
    /// Moves around: scrolling, switching or opening apps.
    case navigate = 1
    /// Changes something reversible: typing, ordinary clicks.
    case input = 2
    /// Could send, delete, pay or otherwise be hard to undo.
    case consequential = 3

    public static func < (lhs: RiskTier, rhs: RiskTier) -> Bool { lhs.rawValue < rhs.rawValue }

    public var description: String {
        switch self {
        case .read: return "read"
        case .navigate: return "navigate"
        case .input: return "input"
        case .consequential: return "consequential"
        }
    }
}

public enum PolicyDecision: Equatable, Sendable, Codable {
    /// Run it now.
    case allow(RiskTier)
    /// Ask the user to confirm first, saying why.
    case confirm(reason: String)
    /// Never run it, saying why.
    case deny(reason: String)
}

/// The safety gate. Every command passes through `evaluate` before it touches the system.
///
/// This lives in plain, tested code on purpose: a small local model has no vendor-side
/// safety screening behind it, so the rules have to be here, readable and auditable.
public struct RiskPolicy: Sendable {
    /// Apps Just Say will not click or type into unless the user changes this list.
    public var protectedBundleIDs: Set<String>
    /// Words in an element's label that make a click consequential.
    public var consequentialWords: Set<String>
    /// Key chords that always need confirmation.
    public var consequentialChords: Set<KeyChord>

    public init(protectedBundleIDs: Set<String>, consequentialWords: Set<String>, consequentialChords: Set<KeyChord>) {
        self.protectedBundleIDs = protectedBundleIDs
        self.consequentialWords = consequentialWords
        self.consequentialChords = consequentialChords
    }

    public static let standard = RiskPolicy(
        protectedBundleIDs: [
            "com.apple.Terminal",
            "com.googlecode.iterm2",
            "dev.warp.Warp-Stable",
            "com.mitchellh.ghostty",
            "com.apple.keychainaccess",
            "com.apple.systempreferences",
            "com.apple.Passwords",
            "com.1password.1password",
            "com.bitwarden.desktop",
        ],
        consequentialWords: [
            "send", "delete", "remove", "erase", "trash", "discard", "destroy",
            "pay", "buy", "purchase", "order", "checkout", "subscribe", "donate", "transfer",
            "submit", "publish", "post", "tweet", "share", "confirm", "approve", "merge",
            "uninstall", "reset", "format", "sign out", "log out", "logout", "unsubscribe",
            "accept", "decline", "reply all",
            "quit", "force quit", "shut down", "restart", "revert", "empty",
        ],
        consequentialChords: [
            KeyChord(modifiers: [.command], key: "q"),
            KeyChord(modifiers: [.command], key: "delete"),
            KeyChord(modifiers: [.command, .shift], key: "delete"),
            KeyChord(modifiers: [.command, .option], key: "escape"),
            KeyChord(modifiers: [.command, .shift], key: "q"),
            KeyChord(modifiers: [.command, .shift], key: "d"),
        ]
    )

    /// Decides whether `command` may run.
    /// - Parameters:
    ///   - target: the element the command acts on, if it was resolved.
    ///   - focused: the element that has keyboard focus, if known (used for typing).
    ///   - frontmostBundleID: the app that would receive the action.
    public func evaluate(_ command: Command,
                         target: UIElementInfo? = nil,
                         focused: UIElementInfo? = nil,
                         frontmostBundleID: String? = nil) -> PolicyDecision {
        switch command {
        case .stop, .showNumbers, .hideNumbers:
            return .allow(.read)
        case .scroll, .openApp, .window:
            return .allow(.navigate)
        default:
            break
        }

        if let bundleID = frontmostBundleID, protectedBundleIDs.contains(bundleID) {
            return .deny(reason: "Just Say doesn’t click or type in this app, to keep it safe. You can change this in Settings.")
        }

        switch command {
        case .type:
            if focused?.isSecure == true {
                return .deny(reason: "That’s a password field. Please type it yourself; Just Say never handles passwords.")
            }
            return .allow(.input)

        case .press(let chord):
            if consequentialChords.contains(chord) {
                return .confirm(reason: "\(chord) can close apps or delete things.")
            }
            return .allow(.input)

        case .click, .doubleClick, .rightClick:
            guard let target else {
                return .confirm(reason: "Just Say isn’t sure what it would be clicking.")
            }
            if target.isSecure {
                return .deny(reason: "That’s a password field. Please use it yourself.")
            }
            if let word = consequentialWord(in: target.label) {
                return .confirm(reason: "“\(target.label)” looks like it could \(word) something.")
            }
            return .allow(.input)

        case .stop, .showNumbers, .hideNumbers, .scroll, .openApp, .window:
            return .allow(.read) // handled above
        }
    }

    /// The first consequential word or phrase found in `label`, matched on whole words.
    public func consequentialWord(in label: String) -> String? {
        let words = Text.words(label)
        let phrase = " " + words.joined(separator: " ") + " "
        return consequentialWords.sorted().first { phrase.contains(" \($0) ") }
    }
}
