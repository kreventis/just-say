import AppKit
import Combine
import JustSayAX
import JustSayCore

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
    }

    struct PendingAction {
        let utterance: String
        let command: Command
        let target: UIElementInfo?
        let snapshot: ScreenSnapshot?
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
        refreshPermissions()
        if keepingStatus { return }
        if case .needsConfirmation = status {} else { status = .idle }
        if canReadScreen { snapshot = ScreenSnapshot.captureFrontmost() }
    }

    // MARK: - Voice

    private var appNames: [String] = []
    private var appNamesDate: Date = .distantPast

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

        guard let command = CommandGrammar.parse(utterance) else {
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

        guard !isPaused else {
            status = .refused("Just Say is paused. Resume it from the menu bar to continue.")
            record(utterance, command, nil, .paused)
            return false
        }

        // Resolve the on-screen target, if the command has one.
        var target: UIElementInfo?
        if let wanted = command.target {
            guard canReadScreen else {
                status = .refused("Just Say needs permission to read the screen. Open Permissions from the menu bar.")
                return false
            }
            let snapshot = self.snapshot ?? ScreenSnapshot.captureFrontmost()
            self.snapshot = snapshot
            switch ElementMatcher.resolve(wanted, in: snapshot?.elements ?? []) {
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
        if let speechConfidence {
            decision = policy.gateSpeech(decision, heard: utterance, confidence: speechConfidence)
        }
        switch decision {
        case .deny(let reason):
            status = .refused(reason)
            record(utterance, command, decision, .denied, target: target)
            return false
        case .confirm(let reason):
            pending = PendingAction(utterance: utterance, command: command, target: target, snapshot: snapshot)
            status = .needsConfirmation("\(reason) \(command.summary)?")
            if let target { overlay.show([target], highlighting: [target.id]) }
            return false
        case .allow:
            perform(command, target: target, snapshot: snapshot, utterance: utterance, decision: decision)
            return true
        }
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
        status = quietly ? .idle : .done("Cancelled. Nothing was changed.")
    }

    private func confirm(_ action: PendingAction) {
        pending = nil
        perform(action.command, target: action.target, snapshot: action.snapshot,
                utterance: action.utterance, decision: .confirm(reason: "confirmed"), confirmed: true)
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
                         utterance: String, decision: PolicyDecision, confirmed: Bool = false) {
        hideCommandBar()
        overlay.hide()
        numbersVisible = false
        self.snapshot = nil

        Task { @MainActor in
            // Let focus return to the target app before sending input.
            try? await Task.sleep(for: .milliseconds(120))
            do {
                let message = try execute(command, target: target, snapshot: snapshot)
                status = .done(message)
                record(utterance, command, decision, confirmed ? .confirmed : .done, target: target, app: snapshot?.appName)
            } catch {
                status = .failed(error.localizedDescription)
                toast.show(error.localizedDescription, symbol: "exclamationmark.triangle.fill", tone: .warning)
                record(utterance, command, decision, .failed, target: target, app: snapshot?.appName,
                       detail: error.localizedDescription)
            }
        }
    }

    private func execute(_ command: Command, target: UIElementInfo?, snapshot: ScreenSnapshot?) throws -> String {
        switch command {
        case .click, .doubleClick, .rightClick:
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
