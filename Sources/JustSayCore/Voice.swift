import Foundation

/// How the talk shortcut (⌃⌥Space) was used. A quick tap opens the command bar for typing;
/// holding it down means "I'm talking".
public enum TalkGesture: Equatable, Sendable {
    case tap
    case hold

    /// Presses shorter than this are taps. Long enough to forgive a slow tap, short enough
    /// that nobody finishes saying a command inside it.
    public static let holdThreshold: Duration = .milliseconds(300)

    public static func classify(heldFor duration: Duration, threshold: Duration = holdThreshold) -> TalkGesture {
        duration < threshold ? .tap : .hold
    }
}

/// What the user said while a confirmation was waiting.
public enum ConfirmationAnswer: Equatable, Sendable {
    case yes
    case no
    /// Something else: a new command, which cancels the pending one.
    case other

    private static let yesPhrases: Set<String> = [
        "yes", "yeah", "yep", "confirm", "do it", "ok", "okay", "go ahead", "yes please", "sure",
    ]
    private static let noPhrases: Set<String> = [
        "no", "nope", "cancel", "stop", "never mind", "dont", "don t", "do not",
    ]

    /// An empty answer counts as yes, because pressing Return on the confirmation means yes.
    public static func classify(_ utterance: String) -> ConfirmationAnswer {
        let answer = Text.normalize(utterance)
        if answer.isEmpty || yesPhrases.contains(answer) { return .yes }
        if noPhrases.contains(answer) { return .no }
        return .other
    }
}

/// Tidies a speech-to-text result before it reaches the command grammar.
public enum Transcript {
    private static let typingVerbs: Set<String> = ["type", "write", "dictate"]

    /// Returns nil when nothing usable was heard.
    ///
    /// Recognizers add sentence punctuation ("Scroll down."). That's stripped for commands, but
    /// kept for dictation ("type see you soon.") because there the user may want it.
    public static func clean(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Text.normalize(text).isEmpty else { return nil }
        let firstWord = Text.words(text).first ?? ""
        if !typingVerbs.contains(firstWord) {
            while let last = text.last, ".!?…,;".contains(last) {
                text.removeLast()
            }
            text = text.trimmingCharacters(in: .whitespaces)
        }
        return text.isEmpty ? nil : text
    }
}

/// Builds the list of words the speech recognizer should expect, from what's on screen.
///
/// Biasing the recognizer towards labels it can see ("Archive", "Reply All") and app names
/// ("Xcode", "Figma") is the single biggest accuracy win for a control app.
public enum Vocabulary {
    /// Phrases that are always worth recognising.
    public static let commandPhrases = [
        "show numbers", "hide numbers", "click", "double click", "right click",
        "scroll down", "scroll up", "open", "switch to", "press", "type", "stop",
    ]

    /// Labels longer than this are sentences, not names, and only add noise.
    public static let maxWords = 4
    public static let maxCharacters = 32

    /// Element labels first, then app names, then command phrases; deduplicated
    /// case-insensitively and capped at `limit`.
    public static func build(elementLabels: [String], appNames: [String], limit: Int = 100) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        func add(_ phrase: String) {
            guard result.count < limit else { return }
            let trimmed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = Text.normalize(trimmed)
            guard !key.isEmpty, trimmed.count <= maxCharacters,
                  key.split(separator: " ").count <= maxWords,
                  Int(key) == nil,
                  seen.insert(key).inserted else { return }
            result.append(trimmed)
        }
        elementLabels.forEach(add)
        appNames.forEach(add)
        commandPhrases.forEach(add)
        return result
    }
}

extension RiskPolicy {
    /// Below this, the recognizer is guessing.
    public static let lowConfidence = 0.45

    /// Spoken commands get one more check than typed ones: when the recognizer wasn't sure
    /// what it heard, anything that changes something is confirmed first.
    ///
    /// - Parameter confidence: 0…1 from the recognizer, or nil when it doesn't report one.
    public func gateSpeech(_ decision: PolicyDecision, heard transcript: String, confidence: Double?) -> PolicyDecision {
        guard let confidence, confidence < Self.lowConfidence else { return decision }
        guard case .allow(let tier) = decision, tier >= .input else { return decision }
        return .confirm(reason: "Just Say isn’t sure it heard “\(transcript)” right.")
    }
}
