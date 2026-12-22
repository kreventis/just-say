import Foundation

/// One spoken request carried out over several steps: look at the screen, take one action,
/// look again. Plain state with no UI or model in it, so every way a run can end is tested.
public struct TaskSession: Sendable {
    public struct Limits: Sendable {
        public var maxSteps = 8
        public var maxDuration: Duration = .seconds(60)
        public init() {}
    }

    /// Why a run ended.
    public enum Ending: Equatable, Sendable {
        /// The planner said the request is finished.
        case finished
        /// The planner found nothing to do. On step 1 that means it didn't understand.
        case nothingToDo
        /// The planner broke the contract.
        case invalid(String)
        case stepLimit
        case timeLimit
        /// The same action on the same screen twice: it isn't working.
        case repeating
        /// A different app came to the front without Just Say opening or clicking into it.
        case appChanged

        public var message: String {
            switch self {
            case .finished: return "Done."
            case .nothingToDo: return "Just Say couldn’t find a way to do that here."
            case .invalid: return "The on-device model gave an answer Just Say can’t use."
            case .stepLimit: return "Stopped after the step limit, to stay safe. Say what to do next."
            case .timeLimit: return "Stopped because it was taking too long. Say what to do next."
            case .repeating: return "Stopped because the same step wasn’t changing anything."
            case .appChanged: return "Stopped because a different app came to the front."
            }
        }
    }

    public enum Next: Equatable, Sendable {
        case act(Command)
        case end(Ending)
    }

    public let utterance: String
    public let limits: Limits
    public let started: ContinuousClock.Instant
    /// Actions taken so far, oldest first.
    public private(set) var steps: [Command] = []
    /// What each step did, in words the planner can still use after the screen changes.
    public private(set) var history: [String] = []
    private var lastScreen: Int?
    /// Each step's description with the screen it was taken on.
    private var taken: [(step: String, screen: Int)] = []
    private var lastBundleID: String?

    public init(utterance: String, limits: Limits = Limits(), started: ContinuousClock.Instant = .now) {
        self.utterance = utterance
        self.limits = limits
        self.started = started
    }

    /// The number the next action will have, from 1.
    public var stepNumber: Int { steps.count + 1 }
    public var previous: Command? { steps.last }

    /// Checks the screen before asking the planner for the next step.
    /// - Parameters:
    ///   - bundleID: the frontmost app.
    public func checkBeforePlanning(bundleID: String?, now: ContinuousClock.Instant = .now) -> Ending? {
        if steps.count >= limits.maxSteps { return .stepLimit }
        if now - started > limits.maxDuration { return .timeLimit }
        if let previous, let lastBundleID, bundleID != lastBundleID {
            switch previous {
            case .openApp, .click, .doubleClick: break
            default: return .appChanged
            }
        }
        return nil
    }

    /// Decides what to do with the planner's answer for the current screen.
    /// - Parameter label: the label of the element the answer would click, if any.
    public func next(_ outcome: Planner.Outcome, screen: Int, label: String? = nil) -> Next {
        switch outcome {
        case .done:
            return .end(steps.isEmpty ? .nothingToDo : .finished)
        case .none:
            return .end(steps.isEmpty ? .nothingToDo : .finished)
        case .invalid(let why):
            return .end(.invalid(why))
        case .command(let command):
            if command == previous, screen == lastScreen { return .end(.repeating) }
            if Self.alreadyTaken(command, label: label, screen: screen, in: taken) { return .end(.finished) }
            return .act(command)
        }
    }

    /// Records an action that ran, with the screen and app it ran on.
    /// - Parameter label: the label of the element it clicked, if any ("Compose").
    public mutating func didAct(_ command: Command, label: String? = nil, screen: Int, bundleID: String?) {
        steps.append(command)
        history.append(Self.describe(command, label: label))
        taken.append((Self.describe(command, label: label), screen))
        lastScreen = screen
        lastBundleID = bundleID
    }

    /// Proposing a step it already took means the planner has nothing new to do. Typing the
    /// same text twice never helps; other steps count as repeats only on the same screen, so
    /// "Next" through a setup wizard still works. Scrolling may always repeat.
    public static func alreadyTaken(_ command: Command, label: String?, screen: Int?,
                                    in taken: [(step: String, screen: Int)]) -> Bool {
        let step = describe(command, label: label)
        switch command {
        case .scroll: return false
        case .type: return taken.contains { $0.step == step }
        default: return taken.contains { $0.step == step && (screen == nil || $0.screen == screen) }
        }
    }

    /// A step in past tense with what it acted on, e.g. Clicked “Compose”, Chose “File › Save”.
    public static func describe(_ command: Command, label: String?) -> String {
        switch command {
        case .type(let text): return "Typed “\(text)”"
        case .press(let chord): return "Pressed \(chord)"
        case .openApp(let name): return "Opened \(name)"
        default: break
        }
        guard let label, !label.isEmpty else { return command.summary }
        switch command {
        case .click where label.contains(" › "): return "Chose “\(label)”"
        case .click: return "Clicked “\(label)”"
        case .doubleClick: return "Double-clicked “\(label)”"
        case .rightClick: return "Right-clicked “\(label)”"
        default: return command.summary
        }
    }

    /// A cheap fingerprint of what's on screen: roles and labels, not positions.
    public static func fingerprint(_ elements: [UIElementInfo]) -> Int {
        var hasher = Hasher()
        for element in elements {
            hasher.combine(element.role)
            hasher.combine(element.label)
        }
        return hasher.finalize()
    }
}
