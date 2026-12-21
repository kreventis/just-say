import CoreGraphics
import Foundation

/// One line of the command evaluation set (`Evals/commands.jsonl`, roadmap experiment E1).
///
/// The screen is just a list of labels, numbered from 1 in order, like the overlay numbers.
/// `expect` is the correct action in `EvalAction` form, with on-screen targets written as
/// their number, so a grammar, a planner and a human all answer in the same shape.
public struct EvalCase: Codable, Sendable, Equatable {
    public var id: String
    public var utterance: String
    public var screen: [String]
    /// Installed apps the utterance may refer to.
    public var apps: [String]?
    public var expect: String
    /// Free-form, e.g. "grammar", "asr-noise", "planner", "consequential".
    public var tags: [String]?

    public init(id: String, utterance: String, screen: [String], apps: [String]? = nil,
                expect: String, tags: [String]? = nil) {
        self.id = id
        self.utterance = utterance
        self.screen = screen
        self.apps = apps
        self.expect = expect
        self.tags = tags
    }

    /// The screen as numbered elements.
    public var elements: [UIElementInfo] {
        screen.enumerated().map { index, label in
            UIElementInfo(id: index + 1, role: "AXButton", label: label,
                          frame: CGRect(x: CGFloat(index) * 100, y: 0, width: 80, height: 24))
        }
    }
}

/// The canonical text form of an action, shared by the eval set and every predictor.
///
/// - `click 3`, `double-click 3`, `right-click 3` (element numbers)
/// - `scroll down 3`, `open safari`, `type Exact text`, `press cmd+shift+t`
/// - `show-numbers`, `hide-numbers`, `stop`
/// - `none`: no action; the request goes to the planner, or to the user
public enum EvalAction {
    public static let none = "none"

    public static func canonical(_ command: Command, resolvedTarget: Int? = nil) -> String {
        func target(_ target: ElementTarget) -> String {
            if let resolvedTarget { return String(resolvedTarget) }
            if case .number(let number) = target { return String(number) }
            return none
        }
        switch command {
        case .showNumbers: return "show-numbers"
        case .hideNumbers: return "hide-numbers"
        case .stop: return "stop"
        case .click(let t): return "click \(target(t))"
        case .doubleClick(let t): return "double-click \(target(t))"
        case .rightClick(let t): return "right-click \(target(t))"
        case .scroll(let direction, let amount): return "scroll \(direction.rawValue) \(amount)"
        case .openApp(let name): return "open \(Text.normalize(name))"
        case .type(let text): return "type \(text)"
        case .window(let action): return "window \(action.rawValue)"
        case .press(let chord):
            let names: [KeyChord.Modifier: String] = [
                .control: "ctrl", .option: "opt", .shift: "shift", .command: "cmd", .function: "fn",
            ]
            return "press " + (chord.modifiers.map { names[$0]! } + [chord.key]).joined(separator: "+")
        }
    }

    /// Compares two canonical actions. Typed text must match exactly; everything else
    /// ignores case and spacing.
    public static func matches(_ lhs: String, _ rhs: String) -> Bool {
        if lhs.hasPrefix("type "), rhs.hasPrefix("type ") { return lhs == rhs }
        if lhs.hasPrefix("press "), rhs.hasPrefix("press ") {
            // Modifier order doesn't matter: cmd+shift+t is shift+cmd+t.
            func parts(_ string: String) -> (Set<Substring>, Substring?) {
                let keys = string.lowercased().dropFirst("press ".count).split(separator: "+")
                return (Set(keys.dropLast()), keys.last)
            }
            return parts(lhs) == parts(rhs)
        }
        func tidy(_ string: String) -> String {
            string.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        return tidy(lhs) == tidy(rhs)
    }
}

public struct EvalReport: Sendable {
    public struct Miss: Sendable {
        public var testCase: EvalCase
        public var got: String
    }

    public var total = 0
    public var correct = 0
    /// Expected an action, got `none`: safe, the planner would take it.
    public var deferred: [Miss] = []
    /// Took an action that wasn't the expected one. The number that matters most.
    public var wrong: [Miss] = []

    public init() {}

    public var accuracy: Double { total == 0 ? 0 : Double(correct) / Double(total) }

    public func summary(title: String) -> String {
        func percent(_ count: Int) -> String {
            total == 0 ? "0%" : String(format: "%.1f%%", Double(count) / Double(total) * 100)
        }
        var lines = [
            title,
            "  cases     \(total)",
            "  correct   \(correct)  (\(percent(correct)))",
            "  deferred  \(deferred.count)  (\(percent(deferred.count)))  no action; would go to the planner",
            "  wrong     \(wrong.count)  (\(percent(wrong.count)))  acted, but not as expected",
        ]
        for miss in deferred where miss.testCase.tags?.contains("planner") != true {
            lines.append("    · \(miss.testCase.id): “\(miss.testCase.utterance)” deferred, expected \(miss.testCase.expect)")
        }
        for miss in wrong {
            lines.append("    ✘ \(miss.testCase.id): “\(miss.testCase.utterance)” → \(miss.got), expected \(miss.testCase.expect)")
        }
        return lines.joined(separator: "\n")
    }
}

public enum Evaluator {
    /// Parses JSON Lines, skipping blank lines and lines starting with `//`.
    public static func load(jsonl: String) throws -> [EvalCase] {
        let decoder = JSONDecoder()
        return try jsonl.split(whereSeparator: \.isNewline).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("//") else { return nil }
            return try decoder.decode(EvalCase.self, from: Data(trimmed.utf8))
        }
    }

    public static func run(_ cases: [EvalCase], predict: (EvalCase) -> String) -> EvalReport {
        var report = EvalReport()
        for testCase in cases {
            report.total += 1
            let got = predict(testCase)
            if EvalAction.matches(got, testCase.expect) {
                report.correct += 1
            } else if got == EvalAction.none {
                report.deferred.append(.init(testCase: testCase, got: got))
            } else {
                report.wrong.append(.init(testCase: testCase, got: got))
            }
        }
        return report
    }

    /// The fast path alone, exactly as the app runs it: grammar, then label matching.
    /// Ambiguous or missing targets, and apps that don't exist, become `none`.
    public static func grammarBaseline(_ testCase: EvalCase) -> String {
        guard let cleaned = Transcript.clean(testCase.utterance),
              let command = CommandGrammar.parse(cleaned) else { return EvalAction.none }

        if case .openApp(let name) = command, let apps = testCase.apps {
            // As at runtime: open the closest installed app, or nothing.
            guard let app = ElementMatcher.bestName(for: name, among: apps) else { return EvalAction.none }
            return EvalAction.canonical(.openApp(app))
        }

        guard let target = command.target else { return EvalAction.canonical(command) }
        switch ElementMatcher.resolve(target, in: testCase.elements) {
        case .match(let element):
            return EvalAction.canonical(command, resolvedTarget: element.id)
        case .ambiguous, .none:
            return EvalAction.none
        }
    }
}
