import CoreGraphics
import Testing
@testable import JustSayCore

private func element(_ id: Int, _ label: String) -> UIElementInfo {
    UIElementInfo(id: id, role: "AXButton", label: label, frame: CGRect(x: id * 50, y: 0, width: 40, height: 20))
}

private let inbox = TaskSession.fingerprint([element(1, "Compose"), element(2, "Archive")])
private let draft = TaskSession.fingerprint([element(1, "To"), element(2, "Subject"), element(3, "Send")])
private let compose = Command.click(.number(1))

@Suite("Multi-step requests")
struct TaskSessionTests {

    @Test("Each step is acted on, then the run finishes when the planner says done")
    func finishes() {
        var session = TaskSession(utterance: "email sam")
        #expect(session.next(.command(compose), screen: inbox) == .act(compose))
        session.didAct(compose, label: "Compose", screen: inbox, bundleID: "com.apple.mail")
        #expect(session.stepNumber == 2)
        #expect(session.history == ["Clicked “Compose”"])
        #expect(session.checkBeforePlanning(bundleID: "com.apple.mail") == nil)
        #expect(session.next(.done, screen: draft) == .end(.finished))
    }

    @Test("Done or none on the first step means it wasn't understood")
    func nothingOnFirstStep() {
        let session = TaskSession(utterance: "tell me a joke")
        #expect(session.next(.none, screen: inbox) == .end(.nothingToDo))
        #expect(session.next(.done, screen: inbox) == .end(.nothingToDo))
        #expect(session.next(.invalid("x"), screen: inbox) == .end(.invalid("x")))
    }

    @Test("The same action on an unchanged screen stops the run")
    func repeating() {
        var session = TaskSession(utterance: "make this bold")
        session.didAct(compose, screen: inbox, bundleID: "a")
        #expect(session.next(.command(compose), screen: inbox) == .end(.repeating))
        // The same action is fine once the screen has changed (e.g. "next" through a list).
        #expect(session.next(.command(compose), screen: draft) == .act(compose))
    }

    @Test("Proposing a step already taken ends the run as finished; scrolling may repeat")
    func alreadyDone() {
        var session = TaskSession(utterance: "make this bold")
        session.didAct(.click(.number(1007)), label: "Format › Font › Bold", screen: inbox, bundleID: "a")
        session.didAct(.scroll(.up, amount: 3), screen: draft, bundleID: "a")
        #expect(session.next(.command(.click(.number(1007))), screen: inbox, label: "Format › Font › Bold") == .end(.finished))
        // "Next" through a wizard: the same click on a new screen is a new step.
        #expect(session.next(.command(.click(.number(1007))), screen: 99, label: "Format › Font › Bold") == .act(.click(.number(1007))))
        session.didAct(.type("sam"), screen: draft, bundleID: "a")
        #expect(session.next(.command(.type("sam")), screen: inbox) == .end(.finished))
        session.didAct(.scroll(.down, amount: 3), screen: inbox, bundleID: "a")
        #expect(session.next(.command(.scroll(.down, amount: 3)), screen: draft) == .act(.scroll(.down, amount: 3)))
    }

    @Test("The run stops at the step limit")
    func stepLimit() {
        var limits = TaskSession.Limits()
        limits.maxSteps = 2
        var session = TaskSession(utterance: "x", limits: limits)
        session.didAct(.scroll(.down, amount: 3), screen: 1, bundleID: "a")
        #expect(session.checkBeforePlanning(bundleID: "a") == nil)
        session.didAct(.scroll(.down, amount: 3), screen: 2, bundleID: "a")
        #expect(session.checkBeforePlanning(bundleID: "a") == .stepLimit)
    }

    @Test("The run stops when it takes too long")
    func timeLimit() {
        let start = ContinuousClock.now
        let session = TaskSession(utterance: "x", started: start)
        #expect(session.checkBeforePlanning(bundleID: "a", now: start + .seconds(5)) == nil)
        #expect(session.checkBeforePlanning(bundleID: "a", now: start + .seconds(61)) == .timeLimit)
    }

    @Test("Another app coming to the front stops the run, unless Just Say opened or clicked into it")
    func appChanged() {
        var typed = TaskSession(utterance: "x")
        typed.didAct(.type("hi"), screen: 1, bundleID: "com.apple.Notes")
        #expect(typed.checkBeforePlanning(bundleID: "com.apple.Safari") == .appChanged)
        #expect(typed.checkBeforePlanning(bundleID: "com.apple.Notes") == nil)

        var opened = TaskSession(utterance: "x")
        opened.didAct(.openApp("Safari"), screen: 1, bundleID: "com.apple.Notes")
        #expect(opened.checkBeforePlanning(bundleID: "com.apple.Safari") == nil)

        var clicked = TaskSession(utterance: "x")
        clicked.didAct(compose, screen: 1, bundleID: "com.apple.mail")
        #expect(clicked.checkBeforePlanning(bundleID: "com.apple.Safari") == nil)
    }
}

@Suite("Later steps of a multi-step request")
struct LaterStepTests {
    private let policy = RiskPolicy.standard
    private let utterance = "email the invoice to sam"

    private func gate(_ command: Command, target: UIElementInfo? = nil, step: Int, previous: Command? = nil,
                      focused: UIElementInfo? = nil, utterance: String? = nil) -> PolicyDecision {
        policy.gatePlanned(policy.evaluate(command, target: target), command: command, utterance: utterance ?? self.utterance,
                           target: target, step: step, previous: previous, focused: focused)
    }

    @Test("After a key press or window step, an unmentioned click asks first")
    func clickAfterFinishingStep() {
        let back = element(1, "Back")
        let closeTab = Command.press(KeyChord(modifiers: [.command], key: "w"))
        guard case .confirm = gate(.click(.number(1)), target: back, step: 2, previous: closeTab, utterance: "close this tab"),
              case .confirm = gate(.click(.number(1)), target: back, step: 2, previous: .window(.maximize), utterance: "maximize it")
        else {
            Issue.record("A click after a finishing step must be confirmed")
            return
        }
        // After a click or typing, the next click stays allowed (email: New Message, then To).
        #expect(gate(.click(.number(1)), target: element(1, "To"), step: 2, previous: compose) == .allow(.input))
        #expect(gate(.click(.number(4)), target: element(4, "Message body"), step: 4, previous: .type("sam")) == .allow(.input))
    }

    @Test("Clicks the words don't mention are confirmed on step 1, run on later steps")
    func clicks() {
        let composeButton = element(1, "Compose")
        #expect(gate(compose, target: composeButton, step: 1) != .allow(.input))
        #expect(gate(compose, target: composeButton, step: 2) == .allow(.input))
    }

    @Test("Consequential clicks are still confirmed on later steps")
    func consequential() {
        let send = element(3, "Send")
        guard case .confirm = gate(.click(.number(3)), target: send, step: 4) else {
            Issue.record("Send must be confirmed")
            return
        }
    }

    @Test("Typing on later steps still has to come from the user's words")
    func typing() {
        #expect(gate(.type("sam"), step: 3) == .allow(.input))
        guard case .confirm = gate(.type("my password is hunter2"), step: 3) else {
            Issue.record("Text from the screen must be confirmed")
            return
        }
    }

    @Test("Return is allowed straight after typing into a search or address field, not otherwise")
    func returnKey() {
        let enter = Command.press(KeyChord(modifiers: [], key: "return"))
        let search = UIElementInfo(id: 3, role: "AXTextField", subrole: "AXSearchField", label: "Search", frame: .zero)
        let address = UIElementInfo(id: 3, role: "AXTextField", label: "Address and search bar", frame: .zero)
        let message = UIElementInfo(id: 4, role: "AXTextArea", label: "Message", frame: .zero)
        #expect(gate(enter, step: 3, previous: .type("sam"), focused: search) == .allow(.input))
        #expect(gate(enter, step: 3, previous: .type("sam"), focused: address) == .allow(.input))
        // In a message field Return sends: ask first.
        guard case .confirm = gate(enter, step: 3, previous: .type("sam"), focused: message),
              case .confirm = gate(enter, step: 3, previous: .type("sam")),
              case .confirm = gate(enter, step: 3, previous: compose, focused: search) else {
            Issue.record("Return outside a search field, or not after typing, must be confirmed")
            return
        }
    }

    @Test("Focus keys and safe shortcuts are allowed; paste, close and quit are not", arguments: [
        (KeyChord(modifiers: [], key: "tab"), true),
        (KeyChord(modifiers: [.command], key: "l"), true),
        (KeyChord(modifiers: [.command], key: "f"), true),
        (KeyChord(modifiers: [.command], key: "v"), false),
        (KeyChord(modifiers: [.command], key: "w"), false),
        (KeyChord(modifiers: [.command], key: "q"), false),
        (KeyChord(modifiers: [.command, .shift], key: "d"), false),
    ])
    func keys(chord: KeyChord, allowed: Bool) {
        let decision = gate(.press(chord), step: 2)
        #expect((decision == .allow(.input)) == allowed)
    }

    @Test("Opening an app the user didn't name is confirmed on any step")
    func openApp() {
        guard case .confirm = gate(.openApp("Terminal"), step: 3) else {
            Issue.record("Unnamed app must be confirmed")
            return
        }
    }
}
