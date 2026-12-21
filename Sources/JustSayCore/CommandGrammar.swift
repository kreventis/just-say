import Foundation

/// The deterministic fast path: turns common utterances into a `Command` with no model.
///
/// Anything this grammar does not recognise returns `nil` and, from Phase 2 on, goes to
/// the local planner. Keep rules here unambiguous; when in doubt, return `nil`.
public enum CommandGrammar {

    public static func parse(_ utterance: String) -> Command? {
        let rawTokens = utterance.split(whereSeparator: \.isWhitespace).map(String.init)
        var items: [(index: Int, word: String)] = []
        for (index, raw) in rawTokens.enumerated() {
            for word in Text.words(raw) { items.append((index, word)) }
        }
        items = stripLeadingFillers(items)
        guard !items.isEmpty else { return nil }

        let words = items.map(\.word)

        // Text to type keeps the speaker's casing and punctuation.
        if ["type", "write", "dictate"].contains(words[0]) {
            guard items.count > 1 else { return nil }
            let text = rawTokens[items[1].index...].joined(separator: " ")
            return .type(text)
        }

        let phrase = stripTrailingPolite(words).joined(separator: " ")

        if stopPhrases.contains(phrase) { return .stop }
        if showNumbersPhrases.contains(phrase) { return .showNumbers }
        if hideNumbersPhrases.contains(phrase) { return .hideNumbers }
        if let chord = shortcuts[phrase] { return .press(chord) }
        if let action = parseWindow(stripTrailingPolite(words)) { return .window(action) }

        let rest = Array(stripTrailingPolite(words).dropFirst())

        switch words[0] {
        case "press", "hit":
            return parseChord(rest).map(Command.press)
        case "scroll":
            return parseScroll(rest)
        case "page" where rest == ["down"]:
            return .press(KeyChord(modifiers: [], key: "pagedown"))
        case "page" where rest == ["up"]:
            return .press(KeyChord(modifiers: [], key: "pageup"))
        default:
            break
        }

        if let (verbLength, kind) = clickVerb(words) {
            let targetItems = Array(items.dropFirst(verbLength))
            return parseTarget(targetItems, rawTokens: rawTokens).map { target in
                switch kind {
                case .single: return .click(target)
                case .double: return .doubleClick(target)
                case .right: return .rightClick(target)
                }
            }
        }

        if let verbLength = openVerbLength(words) {
            let targetItems = Array(items.dropFirst(verbLength))
            let targetWords = targetItems.map(\.word)
            if let number = NumberWords.parse(targetWords) { return .click(.number(number)) }
            let name = appName(from: targetItems, rawTokens: rawTokens)
            return name.isEmpty ? nil : .openApp(name)
        }

        // A bare number clicks that number, as in Voice Control and Talon.
        if let number = NumberWords.parse(stripTrailingPolite(words)) { return .click(.number(number)) }

        return nil
    }

    // MARK: - Vocabulary

    private static let leadingFillers: Set<String> = ["please", "hey", "ok", "okay", "just", "now", "and", "then", "um", "uh"]
    private static let stopPhrases: Set<String> = [
        "stop", "stop it", "stop stop", "cancel", "cancel that", "never mind", "nevermind", "abort", "halt",
    ]
    private static let showNumbersPhrases: Set<String> = [
        "show numbers", "show the numbers", "numbers", "show labels", "show hints", "show me the numbers", "number",
    ]
    private static let hideNumbersPhrases: Set<String> = [
        "hide numbers", "hide the numbers", "clear numbers", "hide labels", "hide hints", "no numbers",
    ]

    /// Spoken names for common shortcuts. Public so the planner's intent check can tell
    /// whether "close this tab" really asked for ⌘W.
    public static let shortcuts: [String: KeyChord] = [
        "undo": KeyChord(modifiers: [.command], key: "z"),
        "redo": KeyChord(modifiers: [.command, .shift], key: "z"),
        "copy": KeyChord(modifiers: [.command], key: "c"),
        "copy that": KeyChord(modifiers: [.command], key: "c"),
        "paste": KeyChord(modifiers: [.command], key: "v"),
        "paste that": KeyChord(modifiers: [.command], key: "v"),
        "cut": KeyChord(modifiers: [.command], key: "x"),
        "select all": KeyChord(modifiers: [.command], key: "a"),
        "save": KeyChord(modifiers: [.command], key: "s"),
        "find": KeyChord(modifiers: [.command], key: "f"),
        "new tab": KeyChord(modifiers: [.command], key: "t"),
        "close tab": KeyChord(modifiers: [.command], key: "w"),
        "close window": KeyChord(modifiers: [.command], key: "w"),
        "new window": KeyChord(modifiers: [.command], key: "n"),
        "reload": KeyChord(modifiers: [.command], key: "r"),
        "refresh": KeyChord(modifiers: [.command], key: "r"),
        "go back": KeyChord(modifiers: [.command], key: "["),
        "go forward": KeyChord(modifiers: [.command], key: "]"),
        "next tab": KeyChord(modifiers: [.control], key: "tab"),
        "previous tab": KeyChord(modifiers: [.control, .shift], key: "tab"),
        "quit app": KeyChord(modifiers: [.command], key: "q"),
        "quit": KeyChord(modifiers: [.command], key: "q"),
        "enter": KeyChord(modifiers: [], key: "return"),
        "escape": KeyChord(modifiers: [], key: "escape"),
    ]

    private enum ClickKind { case single, double, right }

    private static func clickVerb(_ words: [String]) -> (Int, ClickKind)? {
        let two = words.prefix(2).joined(separator: " ")
        switch two {
        case "double click", "double tap": return (2, .double)
        case "right click", "control click", "secondary click": return (2, .right)
        default: break
        }
        if ["doubleclick"].contains(words[0]) { return (1, .double) }
        if ["rightclick"].contains(words[0]) { return (1, .right) }
        if ["click", "tap", "select", "choose", "pick"].contains(words[0]) { return (1, .single) }
        return nil
    }

    private static func openVerbLength(_ words: [String]) -> Int? {
        let two = words.prefix(2).joined(separator: " ")
        if ["switch to", "go to", "bring up", "change to"].contains(two) { return 2 }
        if ["open", "launch", "start", "activate"].contains(words[0]) { return 1 }
        return nil
    }

    // MARK: - Windows

    /// "maximize this window", "make it full screen", "snap left", "minimise".
    /// Only whole phrases about the window match, so "maximize the volume" is left alone.
    static func parseWindow(_ words: [String]) -> WindowAction? {
        let filler: Set<String> = ["this", "the", "current", "my", "that", "it", "window", "app", "a", "to", "go",
                                   "make", "put", "move", "please", "on", "of", "screen", "side", "half", "into", "in"]
        let joined = " " + words.joined(separator: " ") + " "
        let mentionsWindow = words.contains("window") || words.contains("it") || words.contains("this")
            || words.contains("app")

        if joined.contains(" full screen ") || joined.contains(" fullscreen ") {
            let rest = words.filter { !filler.contains($0) && !["full", "fullscreen", "enter", "exit", "leave", "toggle"].contains($0) }
            return rest.isEmpty ? .fullScreen : nil
        }

        let verb: WindowAction?
        let core = words.filter { !filler.contains($0) }
        switch core {
        case ["maximize"], ["maximise"], ["zoom"], ["fill"], ["bigger"], ["enlarge"], ["expand"]:
            verb = .maximize
        case ["minimize"], ["minimise"]:
            verb = .minimize
        case ["center"], ["centre"]:
            verb = .center
        case ["left"], ["snap", "left"], ["tile", "left"]:
            verb = joined.contains(" left half ") || joined.contains(" snap ") || joined.contains(" tile ")
                || joined.contains(" move ") || joined.contains(" left side ") ? .leftHalf : nil
        case ["right"], ["snap", "right"], ["tile", "right"]:
            verb = joined.contains(" right half ") || joined.contains(" snap ") || joined.contains(" tile ")
                || joined.contains(" move ") || joined.contains(" right side ") ? .rightHalf : nil
        default:
            verb = nil
        }
        guard let verb else { return nil }
        // "zoom", "fill" and "bigger" are too vague alone: only "zoom this window" counts.
        if verb == .maximize, !["maximize", "maximise"].contains(core.first ?? ""), !mentionsWindow {
            return nil
        }
        return verb
    }

    // MARK: - Pieces

    private static func stripLeadingFillers(_ items: [(index: Int, word: String)]) -> [(index: Int, word: String)] {
        var items = items[...]
        while let first = items.first, leadingFillers.contains(first.word) { items = items.dropFirst() }
        if items.count >= 2, ["can", "could", "would"].contains(items.first!.word),
           items.dropFirst().first?.word == "you" {
            items = items.dropFirst(2)
        }
        return Array(items)
    }

    private static func stripTrailingPolite(_ words: [String]) -> [String] {
        var words = words
        while let last = words.last, ["please", "now", "thanks", "thank"].contains(last), words.count > 1 {
            words.removeLast()
        }
        if words.last == "you", words.dropLast().last == "thank" { words.removeLast(2) }
        return words
    }

    private static func parseTarget(_ items: [(index: Int, word: String)], rawTokens: [String]) -> ElementTarget? {
        var items = items[...]
        while let first = items.first, ["on", "the", "a", "an", "number"].contains(first.word) { items = items.dropFirst() }
        while let last = items.last, ["button", "link", "please", "now"].contains(last.word), items.count > 1 {
            items = items.dropLast()
        }
        guard let first = items.first, let last = items.last else { return nil }

        if let number = NumberWords.parse(items.map(\.word), allowSoundalikes: true) { return .number(number) }

        let label = rawTokens[first.index...last.index]
            .joined(separator: " ")
            .trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        return label.isEmpty ? nil : .label(label)
    }

    private static func appName(from items: [(index: Int, word: String)], rawTokens: [String]) -> String {
        var items = items[...]
        while let first = items.first, ["the", "my", "app"].contains(first.word) { items = items.dropFirst() }
        while let last = items.last, ["app", "application", "please", "now"].contains(last.word), items.count > 1 {
            items = items.dropLast()
        }
        guard let first = items.first, let last = items.last else { return "" }
        return rawTokens[first.index...last.index]
            .joined(separator: " ")
            .trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
    }

    private static func parseScroll(_ words: [String]) -> Command {
        let set = Set(words)
        let direction: ScrollDirection =
            set.contains("up") ? .up :
            set.contains("left") ? .left :
            set.contains("right") ? .right : .down

        var amount = 3
        if set.contains("top") || set.contains("bottom") || set.contains("all") {
            amount = 100
        } else if set.contains("lot") || set.contains("way") || set.contains("far") {
            amount = 10
        } else if set.contains("little") || set.contains("bit") || set.contains("slightly") {
            amount = 1
        } else {
            let numberWords = words.filter { !["up", "down", "left", "right", "by", "lines", "line", "times"].contains($0) }
            if let number = NumberWords.parse(numberWords), number > 0 { amount = min(number, 100) }
        }
        if set.contains("top") { return .scroll(.up, amount: amount) }
        if set.contains("bottom") { return .scroll(.down, amount: amount) }
        return .scroll(direction, amount: amount)
    }

    private static let modifierWords: [String: KeyChord.Modifier] = [
        "command": .command, "cmd": .command,
        "shift": .shift,
        "option": .option, "alt": .option,
        "control": .control, "ctrl": .control,
        "function": .function, "fn": .function,
    ]

    private static let keyAliases: [String: String] = [
        "enter": "return", "return": "return",
        "esc": "escape", "escape": "escape",
        "backspace": "delete", "delete": "delete",
        "forwarddelete": "forwarddelete",
        "space": "space", "spacebar": "space",
        "tab": "tab",
        "pageup": "pageup", "pagedown": "pagedown",
        "home": "home", "end": "end",
        "minus": "-", "dash": "-", "hyphen": "-", "equals": "=",
        "comma": ",", "period": ".", "dot": ".", "slash": "/", "backslash": "\\",
        "semicolon": ";", "quote": "'", "backtick": "`",
        "leftbracket": "[", "openbracket": "[", "rightbracket": "]", "closebracket": "]",
    ]

    /// Parses "command shift t", "control tab", "f5", "page down", "escape".
    public static func parseChord(_ words: [String]) -> KeyChord? {
        var modifiers: [KeyChord.Modifier] = []
        var keyWords: [String] = []
        for word in words {
            if let modifier = modifierWords[word] {
                modifiers.append(modifier)
            } else if !["plus", "and", "key", "the", "arrow"].contains(word) {
                keyWords.append(word)
            }
        }
        guard !keyWords.isEmpty else { return nil }

        let joined = keyWords.joined()
        var key: String?
        if let alias = keyAliases[joined] {
            key = alias
        } else if KeyChord.knownKeys.contains(joined) {
            key = joined
        } else if let number = NumberWords.parse(keyWords), (0...9).contains(number) {
            key = String(number)
        } else if keyWords.first == "f", let number = NumberWords.parse(Array(keyWords.dropFirst())), (1...12).contains(number) {
            key = "f\(number)"
        }
        guard let key, KeyChord.knownKeys.contains(key) else { return nil }
        return KeyChord(modifiers: modifiers, key: key)
    }
}
