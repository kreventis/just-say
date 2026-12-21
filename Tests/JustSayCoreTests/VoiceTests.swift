import Testing
@testable import JustSayCore

@Suite("Voice")
struct VoiceTests {

    @Test("Short presses are taps, long presses are holds")
    func gesture() {
        #expect(TalkGesture.classify(heldFor: .milliseconds(80)) == .tap)
        #expect(TalkGesture.classify(heldFor: .milliseconds(299)) == .tap)
        #expect(TalkGesture.classify(heldFor: .milliseconds(300)) == .hold)
        #expect(TalkGesture.classify(heldFor: .seconds(2)) == .hold)
    }

    @Test("Confirmation answers", arguments: [
        ("Yes.", ConfirmationAnswer.yes), ("yeah", .yes), ("Do it!", .yes), ("", .yes),
        ("No", .no), ("cancel", .no), ("don't", .no), ("Never mind.", .no),
        ("click 12", .other), ("yes and no", .other),
    ])
    func confirmation(utterance: String, expected: ConfirmationAnswer) {
        #expect(ConfirmationAnswer.classify(utterance) == expected)
    }

    @Test("Recognizer punctuation is stripped from commands")
    func cleansCommands() {
        #expect(Transcript.clean("Scroll down.") == "Scroll down")
        #expect(Transcript.clean("  Open Safari!  ") == "Open Safari")
        #expect(Transcript.clean("Click send?") == "Click send")
        #expect(CommandGrammar.parse(Transcript.clean("Click send?")!) == .click(.label("send")))
    }

    @Test("Dictation keeps its punctuation")
    func keepsDictation() {
        #expect(Transcript.clean("Type see you soon.") == "Type see you soon.")
        #expect(CommandGrammar.parse(Transcript.clean("Type see you soon.")!) == .type("see you soon."))
    }

    @Test("Silence and noise produce nothing")
    func empty() {
        #expect(Transcript.clean("") == nil)
        #expect(Transcript.clean("   ") == nil)
        #expect(Transcript.clean("...") == nil)
    }

    @Test("Vocabulary puts on-screen labels first and drops noise")
    func vocabulary() {
        let words = Vocabulary.build(
            elementLabels: ["Send", "send", "Reply All", "", "12",
                            "This is a long sentence that is not a name at all"],
            appNames: ["Safari", "Send"])
        #expect(Array(words.prefix(3)) == ["Send", "Reply All", "Safari"])
        #expect(!words.contains("12"))
        #expect(!words.contains { $0.hasPrefix("This is") })
        #expect(words.contains("show numbers"))
        #expect(words.filter { $0.lowercased() == "send" }.count == 1)
    }

    @Test("Vocabulary respects its limit")
    func vocabularyLimit() {
        let labels = (0..<500).map { "Item \(Character(UnicodeScalar(65 + $0 % 26)!))\($0 / 26) x" }
        #expect(Vocabulary.build(elementLabels: labels, appNames: [], limit: 50).count == 50)
    }

    @Test("Unsure speech is confirmed before it changes anything")
    func lowConfidence() {
        let policy = RiskPolicy.standard
        let unsure = policy.gateSpeech(.allow(.input), heard: "type hello", confidence: 0.2)
        guard case .confirm = unsure else {
            Issue.record("expected confirmation, got \(unsure)")
            return
        }
        // Looking and moving around stay instant even when unsure.
        #expect(policy.gateSpeech(.allow(.navigate), heard: "scroll down", confidence: 0.2) == .allow(.navigate))
        // Confident speech and recognizers without confidence are unchanged.
        #expect(policy.gateSpeech(.allow(.input), heard: "type hello", confidence: 0.9) == .allow(.input))
        #expect(policy.gateSpeech(.allow(.input), heard: "type hello", confidence: nil) == .allow(.input))
        // Denials are never softened.
        #expect(policy.gateSpeech(.deny(reason: "x"), heard: "x", confidence: 0.1) == .deny(reason: "x"))
    }
}

@Suite("Stemming")
struct StemmingTests {
    @Test("Spoken word endings still match labels", arguments: [
        ("replied", "reply"), ("archives", "archive"), ("saved", "save"),
        ("sending", "send"), ("replies", "reply"), ("deleted", "delete"),
    ])
    func sameStem(spoken: String, label: String) {
        #expect(Text.stem(spoken) == Text.stem(label))
    }

    @Test("Short words and double s are left alone")
    func untouched() {
        #expect(Text.stem("is") == "is")
        #expect(Text.stem("address") == "address")
        #expect(Text.stem("bus") == "bus")
    }
}
