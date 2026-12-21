import CoreGraphics
import Testing
@testable import JustSayCore

private func element(_ id: Int, _ label: String, role: String = "AXButton", secure: Bool = false,
                     enabled: Bool = true, x: CGFloat? = nil) -> UIElementInfo {
    UIElementInfo(id: id, role: role, label: label,
                  frame: CGRect(x: x ?? CGFloat(id * 100), y: 10, width: 80, height: 24),
                  isEnabled: enabled, isSecure: secure)
}

@Suite("Element matching")
struct ElementMatcherTests {
    let screen = [
        element(1, "Send"),
        element(2, "Send Later"),
        element(3, "New Message"),
        element(4, "Archive"),
        element(5, "Reply All"),
        element(6, "Delete", enabled: false),
    ]

    @Test func exactLabelWins() {
        #expect(ElementMatcher.match(label: "send", in: screen) == .match(screen[0]))
        #expect(ElementMatcher.match(label: "New message", in: screen) == .match(screen[2]))
    }

    @Test func toleratesSpeechToTextSlips() {
        #expect(ElementMatcher.match(label: "archiv", in: screen) == .match(screen[3]))
        #expect(ElementMatcher.match(label: "reply all.", in: screen) == .match(screen[4]))
    }

    @Test func numbersResolveById() {
        #expect(ElementMatcher.resolve(.number(3), in: screen) == .match(screen[2]))
        #expect(ElementMatcher.resolve(.number(99), in: screen) == .none)
    }

    @Test func disabledElementsAreSkipped() {
        #expect(ElementMatcher.match(label: "delete", in: screen) == .none)
    }

    @Test func unrelatedLabelsDoNotMatch() {
        #expect(ElementMatcher.match(label: "settings", in: screen) == .none)
    }

    @Test func duplicateLabelsAskWhichOne() {
        let twoSaves = [element(1, "Save"), element(2, "Save")]
        #expect(ElementMatcher.match(label: "save", in: twoSaves) == .ambiguous(twoSaves))
    }

    @Test func appNames() {
        let apps = ["Mail", "Mailplane", "Safari", "Slack", "Visual Studio Code", "Notes"]
        #expect(ElementMatcher.bestName(for: "mail", among: apps) == "Mail")
        #expect(ElementMatcher.bestName(for: "slack", among: apps) == "Slack")
        #expect(ElementMatcher.bestName(for: "visual studio", among: apps) == "Visual Studio Code")
        #expect(ElementMatcher.bestName(for: "photoshop", among: apps) == nil)
    }

    @Test func friendlyRole() {
        #expect(element(1, "x", role: "AXPopUpButton").friendlyRole == "pop up button")
    }
}

@Suite("Risk policy")
struct RiskPolicyTests {
    let policy = RiskPolicy.standard

    @Test func readingAndNavigatingNeverAsk() {
        #expect(policy.evaluate(.showNumbers) == .allow(.read))
        #expect(policy.evaluate(.stop, frontmostBundleID: "com.apple.Terminal") == .allow(.read))
        #expect(policy.evaluate(.scroll(.down, amount: 3)) == .allow(.navigate))
        #expect(policy.evaluate(.openApp("Terminal")) == .allow(.navigate))
    }

    @Test("Consequential labels need confirmation", arguments: ["Send", "Delete Account", "Buy now", "Reply All", "Sign Out"])
    func consequentialClicks(label: String) {
        let decision = policy.evaluate(.click(.label(label)), target: element(1, label))
        guard case .confirm = decision else {
            Issue.record("Expected confirmation for \(label), got \(decision)")
            return
        }
    }

    @Test func ordinaryClicksRun() {
        #expect(policy.evaluate(.click(.number(1)), target: element(1, "Inbox")) == .allow(.input))
        // "Sending" is not the word "send": match whole words only.
        #expect(policy.evaluate(.click(.number(1)), target: element(1, "Sending options")) == .allow(.input))
    }

    @Test func unresolvedTargetsNeedConfirmation() {
        guard case .confirm = policy.evaluate(.click(.label("thing")), target: nil) else {
            Issue.record("Expected confirmation")
            return
        }
    }

    @Test func protectedAppsAreDenied() {
        guard case .deny = policy.evaluate(.type("rm -rf ~"), frontmostBundleID: "com.apple.Terminal") else {
            Issue.record("Expected Terminal to be protected")
            return
        }
        guard case .deny = policy.evaluate(.click(.number(1)), target: element(1, "OK"),
                                           frontmostBundleID: "com.apple.systempreferences") else {
            Issue.record("Expected System Settings to be protected")
            return
        }
    }

    @Test func passwordFieldsAreNeverTouched() {
        let password = element(1, "Password", role: "AXTextField", secure: true)
        guard case .deny = policy.evaluate(.type("hunter2"), focused: password) else {
            Issue.record("Expected typing into a password field to be denied")
            return
        }
        guard case .deny = policy.evaluate(.click(.number(1)), target: password) else {
            Issue.record("Expected clicking a password field to be denied")
            return
        }
    }

    @Test func dangerousShortcutsNeedConfirmation() {
        guard case .confirm = policy.evaluate(.press(KeyChord(modifiers: [.command], key: "q"))) else {
            Issue.record("Expected ⌘Q to need confirmation")
            return
        }
        #expect(policy.evaluate(.press(KeyChord(modifiers: [.command], key: "c"))) == .allow(.input))
    }
}
