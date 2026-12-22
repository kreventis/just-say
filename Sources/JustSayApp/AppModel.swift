import AppKit
import Combine
import JustSayAX
import JustSayCore
import JustSayPlanner

/// The app's state and the single path every command takes:
/// understand → resolve → safety gate → (confirm) → act → log.
@MainActor
final class AppModel: ObservableObject {

    enum Status: Equatable {
        case idle
        case done(String)
        case needsConfirmation(String)
        case refused(String)
        case notUnderstood(String)
        case failed(String)
        /// The local planner is working out what the request means.
        case thinking(String)
    }

    struct PendingAction {
        let utterance: String
        let command: Command
        let target: UIElementInfo?
        let snapshot: ScreenSnapshot?
        var menus: MenuSnapshot? = nil
        /// The planner's answer, when it proposed this action.
        var detail: String? = nil
        /// Runs after the action, when it is one step of a multi-step request.
        var then: (@MainActor () -> Void)? = nil
        /// Steps of the same request already taken before this one.
        var stepsDone = 0
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var pending: PendingAction?
    @Published private(set) var isPaused = false
    @Published private(set) var numbersVisible = false
    @Published private(set) var canReadScreen = Permissions.canReadScreen
    @Published private(set) var canControlInput = Permissions.canControlInput
    /// Increments each time the command bar opens, so the view can reset and refocus.
    @Published private(set) var presentation = 0

    var hasAllPermissions: Bool { canReadScreen && canControlInput }

    let policy = RiskPolicy.standard
    let log = ActionLog(fileURL: ActionLog.defaultURL)
    let overlay = OverlayController()
    let toast = ToastController()

    /// Set by the app delegate: hides the command bar before Just Say acts, so keystrokes
    /// and clicks land in the app the user was looking at.
    var hideCommandBar: () -> Void = {}
    /// Set by the app delegate: silences the microphone when Just Say pauses.
    var willPause: () -> Void = {}
    /// Set by the app delegate: shows the command bar when a background step (the planner)
    /// ends with a question or a problem the user needs to see.
    var requestAttention: () -> Void = {}

    /// The local planner for requests the built-in commands don't cover. Apple's on-device
    /// model when Apple Intelligence is on; a llama.cpp server on this Mac when
    /// `PlannerURL` is set; off with `defaults write com.kreventis.justsay PlannerEnabled -bool NO`.
    let planner: (any PlannerBackend)? = AppModel.configuredPlanner()
    private var planTask: Task<Void, Never>?
    private var planGeneration = 0

    private static func configuredPlanner() -> (any PlannerBackend)? {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "PlannerEnabled") as? Bool == false { return nil }
        if let string = defaults.string(forKey: "PlannerURL"), let url = URL(string: string),
           var backend = try? LlamaServerBackend(baseURL: url) {
            backend.timeout = 4
            return backend
        }
        if #available(macOS 26.0, *), AppleIntelligenceBackend.isAvailable {
            return AppleIntelligenceBackend()
        }
        return nil
    }

    /// Loads the planner's model while the user is still speaking.
    func prewarmPlanner() {
        guard planner != nil else { return }
        if #available(macOS 26.0, *), planner is AppleIntelligenceBackend {
            AppleIntelligenceBackend.prewarm()
        }
    }

    private var snapshot: ScreenSnapshot?

    // MARK: - Lifecycle

    func refreshPermissions() {
        canReadScreen = Permissions.canReadScreen
        canControlInput = Permissions.canControlInput
    }

    /// Called when the command bar opens: like pressing the talk key, this is when Just Say
    /// takes its look at the screen, so the work is done before the user finishes.
    ///
    /// - Parameter keepingStatus: true when voice opens the bar to show a question or a
    ///   problem; the message and the numbered snapshot it refers to must survive.
    func commandBarWillOpen(keepingStatus: Bool = false) {
        presentation += 1
        prewarmPlanner()
        refreshPermissions()
        if keepingStatus { return }
        if case .needsConfirmation = status {} else { status = .idle }
        if canReadScreen { snapshot = ScreenSnapshot.captureFrontmost() }
    }

    // MARK: - Voice

    private var appNames: [String] = []
    private var appNamesDate: Date = .distantPast

    private func appExists(named name: String) -> Bool {
        if appNames.isEmpty || Date().timeIntervalSince(appNamesDate) > 300 {
            appNames = AppCatalog.names()
            appNamesDate = Date()
        }
        return ElementMatcher.bestName(for: name, among: appNames) != nil
    }

    /// Called on talk-key down. Looks at the screen while the user is still speaking and
    /// returns the words the recognizer should expect.
    func prepareForSpeech() -> [String] {
        refreshPermissions()
        // Keep the snapshot the user is answering about (numbers on screen, a pending question).
        if pending == nil && !numbersVisible, canReadScreen {
            snapshot = ScreenSnapshot.captureFrontmost()
        }
        if Date().timeIntervalSince(appNamesDate) > 300 {
            appNames = AppCatalog.names()
            appNamesDate = Date()
        }
        return Vocabulary.build(elementLabels: snapshot?.elements.map(\.label) ?? [], appNames: appNames)
    }

    /// Key-up to final text for the last spoken command, shown in the menu so anyone can
    /// check the latency claims on their own Mac.
    @Published private(set) var lastSpeechLatency: String?

    func noteSpeechLatency(_ milliseconds: Int, engine: String) {
        lastSpeechLatency = "\(milliseconds) ms · \(engine)"
    }

    /// Runs what the user said. Returns true when the command was carried out (or is running).
    @discardableResult
    func submitSpoken(_ transcript: String, confidence: Double?) -> Bool {
        submit(transcript, speechConfidence: .some(confidence))
    }

    func commandBarDidClose() {
        if pending != nil { cancelPending(quietly: true) }
    }

    // MARK: - Commands

    /// Handles one utterance. Returns true when the command bar should close.
    ///
    /// - Parameter speechConfidence: nil for typed commands; for spoken ones, the recognizer's
    ///   confidence (itself nil when the engine doesn't report one).
    @discardableResult
    func submit(_ rawUtterance: String, speechConfidence: Double?? = nil) -> Bool {
        let utterance = rawUtterance.trimmingCharacters(in: .whitespacesAndNewlines)
        cancelPlanning()

        if let pending {
            switch ConfirmationAnswer.classify(utterance) {
            case .yes:
                confirm(pending)
                return true
            case .no:
                cancelPending()
                return false
            case .other:
                cancelPending(quietly: true)
            }
        }

        guard !utterance.isEmpty else { return false }

        var parsed = CommandGrammar.parse(utterance)
        // "start over" parses as opening an app called "over"; if no such app exists, the
        // planner gets a chance instead.
        if case .openApp(let name) = parsed, planner != nil, !appExists(named: name) { parsed = nil }

        guard let command = parsed else {
            if let planner, !isPaused, canReadScreen {
                startPlanning(utterance, speechConfidence: speechConfidence, using: planner)
                return false
            }
            status = .notUnderstood(speechConfidence == nil
                ? "Just Say didn’t catch that. Try “show numbers”, “click 12” or “open Safari”."
                : "Heard “\(utterance)”, but that isn’t a command Just Say knows yet. Try “show numbers”, “click 12” or “open Safari”.")
            record(utterance, nil, nil, .notUnderstood)
            return false
        }

        switch command {
        case .stop:
            stopEverything(utterance)
            return true
        case .showNumbers:
            showNumbers()
            record(utterance, command, .allow(.read), .done)
            return true
        case .hideNumbers:
            hideNumbers()
            record(utterance, command, .allow(.read), .done)
            return true
        default:
            break
        }

        return run(command, utterance: utterance, speechConfidence: speechConfidence,
                   snapshot: self.snapshot, menus: nil, planned: nil)
    }

    /// Everything after understanding: resolve the target, apply the safety gates, then ask,
    /// refuse or act. Typed, spoken and planned commands all end up here.
    ///
    /// - Parameters:
    ///   - snapshot: the screen the command refers to; captured now if nil.
    ///   - planned: the planner's raw answer when the command came from the planner.
    ///   - menus: menu commands the planner was offered; only planned commands may use them.
    ///   - step: which step of a multi-step request this is (1 for everything else).
    ///   - then: runs after the action succeeds, to take the next step.
    private func run(_ command: Command, utterance: String, speechConfidence: Double??,
                     snapshot pinned: ScreenSnapshot?, menus: MenuSnapshot?, planned: String?,
                     step: Int = 1, previous: Command? = nil, then: (@MainActor () -> Void)? = nil) -> Bool {
        guard !isPaused else {
            status = .refused("Just Say is paused. Resume it from the menu bar to continue.")
            record(utterance, command, nil, .paused)
            return false
        }

        // Resolve the on-screen target, if the command has one.
        var target: UIElementInfo?
        var snapshot = pinned
        if let wanted = command.target {
            guard canReadScreen else {
                status = .refused("Just Say needs permission to read the screen. Open Permissions from the menu bar.")
                return false
            }
            snapshot = snapshot ?? ScreenSnapshot.captureFrontmost()
            self.snapshot = snapshot
            let candidates = (snapshot?.elements ?? []) + (planned != nil ? menus?.items ?? [] : [])
            switch ElementMatcher.resolve(wanted, in: candidates) {
            case .match(let element):
                target = element
            case .ambiguous(let candidates):
                overlay.show(snapshot?.elements ?? [], highlighting: Set(candidates.map(\.id)))
                numbersVisible = true
                status = .notUnderstood("There’s more than one “\(Self.label(of: wanted))”. Say the number you want.")
                return false
            case .none:
                status = .notUnderstood(Self.notFoundMessage(for: wanted))
                record(utterance, command, nil, .failed, detail: "target not found")
                return false
            }
        }

        var decision = policy.evaluate(command, target: target, focused: snapshot?.focused,
                                       frontmostBundleID: snapshot?.bundleID)
        if let speechConfidence, step == 1 {
            decision = policy.gateSpeech(decision, heard: utterance, confidence: speechConfidence)
        }
        if planned != nil {
            decision = policy.gatePlanned(decision, command: command, utterance: utterance, target: target,
                                          step: step, previous: previous, focused: snapshot?.focused)
        }
        switch decision {
        case .deny(let reason):
            status = .refused(reason)
            record(utterance, command, decision, .denied, target: target, detail: planned)
            return false
        case .confirm(let reason):
            pending = PendingAction(utterance: utterance, command: command, target: target, snapshot: snapshot,
                                    menus: menus, detail: planned, then: then, stepsDone: step - 1)
            status = .needsConfirmation("\(step > 1 ? "Step \(step): " : "")\(reason) \(command.summary)?")
            if let target { overlay.show([target], highlighting: [target.id]) }
            return false
        case .allow:
            perform(command, target: target, snapshot: snapshot, menus: menus, utterance: utterance,
                    decision: decision, detail: planned, then: then)
            return true
        }
    }

    // MARK: - Planner

    /// How long to let the app react to a step before looking at the screen again.
    private static let settleTime: Duration = .milliseconds(600)

    /// Hands a request the built-in commands don't cover to the planner, which carries it out
    /// one step at a time: look at the screen, take one action, look again.
    private func startPlanning(_ utterance: String, speechConfidence: Double??, using planner: any PlannerBackend) {
        let pinned = snapshot ?? ScreenSnapshot.captureFrontmost()
        planStep(TaskSession(utterance: utterance), speechConfidence: speechConfidence, using: planner, screen: pinned)
    }

    /// Asks the planner for the next step. Its answer is resolved against the screen the prompt
    /// described, never a newer one, and dropped if anything newer happened in the meantime
    /// (another command, a cancel, a pause, the talk key).
    private func planStep(_ session: TaskSession, speechConfidence: Double??, using planner: any PlannerBackend,
                          screen pinned: ScreenSnapshot?) {
        if let ending = session.checkBeforePlanning(bundleID: pinned?.bundleID) {
            endTask(session, ending, detail: nil)
            return
        }
        snapshot = pinned
        let menus = pinned.map { MenuSnapshot.capture(processID: $0.processID) }
        let menuItems = menus?.items ?? []
        planGeneration += 1
        let generation = planGeneration
        status = .thinking(session.steps.isEmpty
            ? "Working out “\(session.utterance)”…"
            : "Step \(session.stepNumber): working out what’s next…")

        let elements = pinned?.elements ?? []
        let appName = pinned?.appName
        let history = session.history
        planTask = Task { @MainActor [weak self] in
            let result: Result<PlannerRunner.Result, Error>
            do {
                result = .success(try await PlannerRunner.plan(session.utterance, elements: elements, menuItems: menuItems,
                                                               appName: appName, history: history, using: planner,
                                                               timeout: .seconds(6)))
            } catch {
                result = .failure(error)
            }
            guard let self, !Task.isCancelled, generation == self.planGeneration else { return }
            self.planTask = nil
            self.finishStep(session, result: result, speechConfidence: speechConfidence, using: planner,
                            screen: pinned, menus: menus)
        }
    }

    private func finishStep(_ session: TaskSession, result: Result<PlannerRunner.Result, Error>,
                            speechConfidence: Double??, using planner: any PlannerBackend,
                            screen pinned: ScreenSnapshot?, menus: MenuSnapshot?) {
        let plan: PlannerRunner.Result
        switch result {
        case .failure(let error):
            let prefix = session.steps.isEmpty ? "" : "Stopped after \(session.steps.count) step\(session.steps.count == 1 ? "" : "s"). "
            status = .failed("\(prefix)The on-device model didn’t answer: \(error.localizedDescription)")
            record(session.utterance, nil, nil, .failed, detail: "planner error: \(error.localizedDescription)")
            requestAttention()
            return
        case .success(let success):
            plan = success
        }

        let detail = "step \(session.stepNumber), planner \(Int(plan.latency / .milliseconds(1))) ms: \(plan.raw.prefix(200))"
        let screen = TaskSession.fingerprint(pinned?.elements ?? [])
        let candidates = (pinned?.elements ?? []) + (menus?.items ?? [])
        func label(of command: Command) -> String? {
            guard case .number(let id) = command.target else { return nil }
            return candidates.first { $0.id == id }?.label
        }
        let proposedLabel: String? = if case .command(let command) = plan.outcome { label(of: command) } else { nil }
        switch session.next(plan.outcome, screen: screen, label: proposedLabel) {
        case .end(let ending):
            endTask(session, ending, detail: detail)
        case .act(let command):
            let step = session.stepNumber
            let ran = run(command, utterance: session.utterance, speechConfidence: speechConfidence,
                          snapshot: pinned, menus: menus, planned: detail, step: step, previous: session.previous,
                          then: { [weak self] in
                              var next = session
                              next.didAct(command, label: proposedLabel, screen: screen, bundleID: pinned?.bundleID)
                              self?.continueTask(next, speechConfidence: speechConfidence, using: planner)
                          })
            if ran {
                toast.show(step == 1 ? command.summary : "Step \(step): \(command.summary)", symbol: "sparkles", tone: .success)
            } else {
                // Waiting for a yes, or stopped (refused, target gone); either way the user needs to see it.
                requestAttention()
            }
        }
    }

    /// After a step: let the app react, look at the screen again, and plan the next step.
    private func continueTask(_ session: TaskSession, speechConfidence: Double??, using planner: any PlannerBackend) {
        let generation = planGeneration
        status = .thinking("Step \(session.steps.count) done: \(session.steps.last?.summary ?? "")")
        planTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.settleTime)
            guard let self, !Task.isCancelled, generation == self.planGeneration, !self.isPaused else { return }
            self.planStep(session, speechConfidence: speechConfidence, using: planner,
                          screen: ScreenSnapshot.captureFrontmost())
        }
    }

    private func endTask(_ session: TaskSession, _ ending: TaskSession.Ending, detail: String?) {
        snapshot = nil
        let steps = session.steps.count
        switch ending {
        case .nothingToDo where steps == 0, .invalid where steps == 0:
            status = .notUnderstood("Heard “\(session.utterance)”, but Just Say couldn’t find a way to do that here.")
            record(session.utterance, nil, nil, .notUnderstood, detail: detail)
            requestAttention()
        case .finished, .nothingToDo:
            if steps > 1 {
                status = .done("Done in \(steps) steps: \(session.history.joined(separator: " → "))")
                toast.show("Done in \(steps) steps", symbol: "checkmark.circle.fill", tone: .success)
            } else if case .thinking = status {
                status = .done("Done: \(session.history.first ?? "nothing to do").")
            }
        default:
            status = .failed("\(ending.message)\(steps > 0 ? " Finished \(steps) step\(steps == 1 ? "" : "s") first." : "")")
            record(session.utterance, nil, nil, .failed, detail: [ending.message, detail].compactMap { $0 }.joined(separator: " · "))
            requestAttention()
        }
    }

    /// Drops any planner request still running. Called on a new talk-key press too, so an old
    /// plan never lands while the user is saying something new.
    func cancelPlanning() {
        planTask?.cancel()
        planTask = nil
        planGeneration += 1
        if case .thinking = status { status = .idle }
    }

    func confirmPending() {
        guard let pending else { return }
        confirm(pending)
        hideCommandBar()
    }

    func cancelPending(quietly: Bool = false) {
        guard let pending else { return }
        record(pending.utterance, pending.command, nil, .cancelled, target: pending.target)
        self.pending = nil
        overlay.hide()
        numbersVisible = false
        let done = pending.stepsDone
        status = quietly ? .idle : .done(done == 0
            ? "Cancelled. Nothing was changed."
            : "Stopped. The \(done) step\(done == 1 ? "" : "s") before this one already ran.")
    }

    private func confirm(_ action: PendingAction) {
        pending = nil
        perform(action.command, target: action.target, snapshot: action.snapshot, menus: action.menus,
                utterance: action.utterance, decision: .confirm(reason: "confirmed"), confirmed: true,
                detail: action.detail, then: action.then)
    }

    // MARK: - Global controls

    func toggleNumbers() {
        numbersVisible ? hideNumbers() : showNumbers()
    }

    func showNumbers() {
        guard canReadScreen else {
            toast.show("Allow screen reading in Permissions first", symbol: "lock.fill", tone: .warning)
            return
        }
        snapshot = ScreenSnapshot.captureFrontmost()
        let elements = snapshot?.elements ?? []
        overlay.show(elements)
        numbersVisible = true
        if elements.isEmpty {
            toast.show("Nothing clickable found in this window", symbol: "eye.slash", tone: .neutral)
        }
    }

    func hideNumbers() {
        overlay.hide()
        numbersVisible = false
    }

    /// The panic button: cancel everything and pause until the user resumes.
    func panic() {
        willPause()
        cancelPlanning()
        pending = nil
        overlay.hide()
        numbersVisible = false
        hideCommandBar()
        isPaused = true
        status = .done("Paused. Just Say won’t act until you resume it.")
        toast.show("Just Say paused", symbol: "pause.circle.fill", tone: .warning)
        record("⌃⌥⎋", .stop, .allow(.read), .paused)
    }

    func togglePause() {
        if isPaused {
            isPaused = false
            status = .idle
            toast.show("Just Say resumed", symbol: "play.circle.fill", tone: .success)
        } else {
            panic()
        }
    }

    private func stopEverything(_ utterance: String) {
        pending = nil
        overlay.hide()
        numbersVisible = false
        status = .done("Stopped.")
        toast.show("Stopped", symbol: "stop.circle.fill", tone: .neutral)
        record(utterance, .stop, .allow(.read), .done)
    }

    // MARK: - Acting

    private func perform(_ command: Command, target: UIElementInfo?, snapshot: ScreenSnapshot?,
                         menus: MenuSnapshot? = nil, utterance: String, decision: PolicyDecision, confirmed: Bool = false,
                         detail: String? = nil, then: (@MainActor () -> Void)? = nil) {
        hideCommandBar()
        overlay.hide()
        numbersVisible = false
        self.snapshot = nil
        // A newer command, a cancel or the talk key in the meantime ends a multi-step request.
        let generation = planGeneration

        Task { @MainActor in
            // Let focus return to the target app before sending input.
            try? await Task.sleep(for: .milliseconds(120))
            do {
                let message = try execute(command, target: target, snapshot: snapshot, menus: menus)
                status = .done(message)
                record(utterance, command, decision, confirmed ? .confirmed : .done, target: target, app: snapshot?.appName,
                       detail: detail)
                if let then, generation == planGeneration, !isPaused { then() }
            } catch {
                status = .failed(error.localizedDescription)
                toast.show(error.localizedDescription, symbol: "exclamationmark.triangle.fill", tone: .warning)
                record(utterance, command, decision, .failed, target: target, app: snapshot?.appName,
                       detail: [detail, error.localizedDescription].compactMap { $0 }.joined(separator: " · "))
            }
        }
    }

    private func execute(_ command: Command, target: UIElementInfo?, snapshot: ScreenSnapshot?,
                         menus: MenuSnapshot?) throws -> String {
        switch command {
        case .click, .doubleClick, .rightClick:
            // Menu commands have no place on screen: they are chosen, never clicked at a point.
            if let target, target.id >= MenuSnapshot.firstID {
                guard case .click = command, let menus else {
                    throw ExecutionError("That menu command can only be chosen, not clicked.")
                }
                try Executor.chooseMenuItem(target, in: menus)
                return "Chose \(target.label)."
            }
            guard let target, let snapshot else { throw ExecutionError("That element is no longer on screen.") }
            let kind: Executor.ClickKind = switch command {
            case .doubleClick: .double
            case .rightClick: .right
            default: .single
            }
            try Executor.click(target, in: snapshot, kind: kind)
            let name = target.label.isEmpty ? target.friendlyRole : "“\(target.label)”"
            return "Clicked \(name)."
        case .scroll(let direction, let amount):
            let center = snapshot?.windowFrame.map { CGPoint(x: $0.midX, y: $0.midY) }
            try Executor.scroll(direction, amount: amount, at: center)
            return "Scrolled \(direction.rawValue)."
        case .type(let text):
            try Executor.type(text)
            return "Typed \(text.count) characters."
        case .press(let chord):
            try Executor.press(chord)
            return "Pressed \(chord)."
        case .openApp(let name):
            let opened = try Executor.openApp(named: name)
            return "Opened \(opened)."
        case .window(let action):
            try Executor.window(action, processID: snapshot?.processID)
            return "\(action.summary)."
        case .showNumbers, .hideNumbers, .stop:
            return "Done."
        }
    }

    // MARK: - Helpers

    private func record(_ utterance: String, _ command: Command?, _ decision: PolicyDecision?,
                        _ outcome: ActionLogEntry.Outcome, target: UIElementInfo? = nil,
                        app: String? = nil, detail: String? = nil) {
        let entry = ActionLogEntry(utterance: utterance, command: command, decision: decision, outcome: outcome,
                                   app: app ?? snapshot?.appName, targetLabel: target?.label, detail: detail)
        Task { await log.append(entry) }
    }

    private static func label(of target: ElementTarget) -> String {
        switch target {
        case .number(let number): return String(number)
        case .label(let label): return label
        }
    }

    private static func notFoundMessage(for target: ElementTarget) -> String {
        switch target {
        case .number(let number):
            return "There’s no number \(number) on screen. Say “show numbers” to see them."
        case .label(let label):
            return "Couldn’t find “\(label)” in this window. Say “show numbers” to see what’s clickable."
        }
    }
}
