import Testing
@testable import JustSayCore

@Suite("Command grammar")
struct CommandGrammarTests {

    @Test("Bare and spoken numbers click", arguments: [
        ("12", 12), ("twelve", 12), ("click 12", 12), ("click on twelve", 12),
        ("tap number 7", 7), ("click twenty one", 21), ("Click 3.", 3), ("please click 4 please", 4),
    ])
    func numbersClick(utterance: String, number: Int) {
        #expect(CommandGrammar.parse(utterance) == .click(.number(number)))
    }

    @Test("Speech-to-text soundalikes after click", arguments: [("click to", 2), ("click for", 4), ("tap ate", 8)])
    func soundalikes(utterance: String, number: Int) {
        #expect(CommandGrammar.parse(utterance) == .click(.number(number)))
    }

    @Test func soundalikesAloneAreNotNumbers() {
        #expect(CommandGrammar.parse("to") == nil)
        #expect(CommandGrammar.parse("for") == nil)
    }

    @Test func clickByLabelKeepsCasing() {
        #expect(CommandGrammar.parse("click the Send button") == .click(.label("Send")))
        #expect(CommandGrammar.parse("click on New Message") == .click(.label("New Message")))
        #expect(CommandGrammar.parse("select Downloads.") == .click(.label("Downloads")))
    }

    @Test func doubleAndRightClick() {
        #expect(CommandGrammar.parse("double click 5") == .doubleClick(.number(5)))
        #expect(CommandGrammar.parse("double-click Documents") == .doubleClick(.label("Documents")))
        #expect(CommandGrammar.parse("right click 9") == .rightClick(.number(9)))
    }

    @Test func clickWithoutTargetIsNotUnderstood() {
        #expect(CommandGrammar.parse("click") == nil)
        #expect(CommandGrammar.parse("click the") == nil)
    }

    @Test func numbersOverlay() {
        #expect(CommandGrammar.parse("show numbers") == .showNumbers)
        #expect(CommandGrammar.parse("Show the numbers.") == .showNumbers)
        #expect(CommandGrammar.parse("hide numbers") == .hideNumbers)
    }

    @Test("Stop always wins", arguments: ["stop", "Stop!", "cancel", "never mind", "stop stop"])
    func stop(utterance: String) {
        #expect(CommandGrammar.parse(utterance) == .stop)
    }

    @Test func typePreservesTextExactly() {
        #expect(CommandGrammar.parse("type Hello, World!") == .type("Hello, World!"))
        #expect(CommandGrammar.parse("please type see you at 5pm") == .type("see you at 5pm"))
        #expect(CommandGrammar.parse("type stop") == .type("stop"))
        #expect(CommandGrammar.parse("type") == nil)
    }

    @Test func openAndSwitchApps() {
        #expect(CommandGrammar.parse("open Slack") == .openApp("Slack"))
        #expect(CommandGrammar.parse("switch to Safari") == .openApp("Safari"))
        #expect(CommandGrammar.parse("open the Notes app") == .openApp("Notes"))
        #expect(CommandGrammar.parse("launch Visual Studio Code") == .openApp("Visual Studio Code"))
        #expect(CommandGrammar.parse("open 12") == .click(.number(12)))
    }

    @Test func scroll() {
        #expect(CommandGrammar.parse("scroll down") == .scroll(.down, amount: 3))
        #expect(CommandGrammar.parse("scroll up a lot") == .scroll(.up, amount: 10))
        #expect(CommandGrammar.parse("scroll down a little") == .scroll(.down, amount: 1))
        #expect(CommandGrammar.parse("scroll down 5") == .scroll(.down, amount: 5))
        #expect(CommandGrammar.parse("scroll to the top") == .scroll(.up, amount: 100))
        #expect(CommandGrammar.parse("scroll") == .scroll(.down, amount: 3))
    }

    @Test func pressKeys() {
        #expect(CommandGrammar.parse("press command shift t") == .press(KeyChord(modifiers: [.command, .shift], key: "t")))
        #expect(CommandGrammar.parse("press enter") == .press(KeyChord(modifiers: [], key: "return")))
        #expect(CommandGrammar.parse("hit escape") == .press(KeyChord(modifiers: [], key: "escape")))
        #expect(CommandGrammar.parse("press control tab") == .press(KeyChord(modifiers: [.control], key: "tab")))
        #expect(CommandGrammar.parse("press f five") == .press(KeyChord(modifiers: [], key: "f5")))
        #expect(CommandGrammar.parse("press command one") == .press(KeyChord(modifiers: [.command], key: "1")))
        #expect(CommandGrammar.parse("press down arrow") == .press(KeyChord(modifiers: [], key: "down")))
        #expect(CommandGrammar.parse("page down") == .press(KeyChord(modifiers: [], key: "pagedown")))
        #expect(CommandGrammar.parse("press command") == nil)
        #expect(CommandGrammar.parse("press banana") == nil)
    }

    @Test func namedShortcuts() {
        #expect(CommandGrammar.parse("undo") == .press(KeyChord(modifiers: [.command], key: "z")))
        #expect(CommandGrammar.parse("Copy that.") == .press(KeyChord(modifiers: [.command], key: "c")))
        #expect(CommandGrammar.parse("select all") == .press(KeyChord(modifiers: [.command], key: "a")))
        #expect(CommandGrammar.parse("go back") == .press(KeyChord(modifiers: [.command], key: "[")))
    }

    @Test("Open-ended requests are left for the planner", arguments: [
        "reply to the last email from Priya", "what's on my screen", "make this bold", "",
    ])
    func unknown(utterance: String) {
        #expect(CommandGrammar.parse(utterance) == nil)
    }

    @Test func chordDescription() {
        #expect(KeyChord(modifiers: [.shift, .command], key: "t").description == "⇧⌘T")
        #expect(KeyChord(modifiers: [], key: "return").description == "Return")
    }
}

@Suite("Window commands")
struct WindowCommandTests {
    @Test("Window phrases", arguments: [
        ("Can you maximize this window", WindowAction.maximize),
        ("maximize", .maximize), ("maximise the window please", .maximize), ("zoom this window", .maximize),
        ("make the window bigger", .maximize),
        ("can you minimize this window", .minimize), ("minimise", .minimize),
        ("make it full screen", .fullScreen), ("go full screen", .fullScreen), ("exit full screen", .fullScreen),
        ("fullscreen", .fullScreen),
        ("snap left", .leftHalf), ("move this window to the left half", .leftHalf), ("left half", .leftHalf),
        ("snap right", .rightHalf), ("move it to the right side", .rightHalf),
        ("center this window", .center), ("centre the window", .center),
    ])
    func phrases(utterance: String, expected: WindowAction) {
        #expect(CommandGrammar.parse(utterance) == .window(expected))
    }

    @Test("Things that aren't about the window are left alone", arguments: [
        "zoom", "maximize the volume", "left", "fill in the form", "make it bigger font", "full screen mode for video now please",
    ])
    func notWindow(utterance: String) {
        if case .window = CommandGrammar.parse(utterance) {
            Issue.record("\(utterance) parsed as a window command")
        }
    }

    @Test("Window commands navigate; they never need confirmation")
    func policy() {
        #expect(RiskPolicy.standard.evaluate(.window(.maximize)) == .allow(.navigate))
    }
}
