import AppKit
import Combine
import JustSayAX
import JustSayCore
import JustSayVoice

/// Hold-to-talk on ⌃⌥Space.
///
/// The decisions live in `TalkKey` (JustSayCore, unit-tested); this class only performs its
/// effects. Key-down starts the microphone and looks at the screen straight away, so the first
/// word isn't lost and the vocabulary is ready. A tap throws the audio away and opens the
/// command bar. A hold sends the final transcript through `AppModel.submitSpoken`, the same
/// path typed commands take.
@MainActor
final class VoiceController: ObservableObject {
    @Published private(set) var phase: TalkKey.Phase = .idle
    @Published private(set) var level: Float = 0
    @Published private(set) var partial = ""

    private let model: AppModel
    private let transcriber: any Transcriber
    private let hud: ListeningHUDController
    private var key = TalkKey()
    private var pressStart: ContinuousClock.Instant?
    private var timers: [Task<Void, Never>] = []
    private var startError: String?
    private var results: [Int: TranscriptResult] = [:]
    private var sleepObserver: NSObjectProtocol?

    /// Called when a spoken command needs the user's eyes: a question to confirm, or a problem.
    var showCommandBar: () -> Void = {}
    /// Called on a tap.
    var toggleCommandBar: () -> Void = {}

    init(model: AppModel, transcriber: any Transcriber = AppleSpeechTranscriber()) {
        self.model = model
        self.transcriber = transcriber
        hud = ListeningHUDController()
        hud.attach(self)
        // Never keep the microphone open across sleep, whatever state the keys are in.
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }
    }

    // MARK: - Inputs

    func keyDown() {
        let wasIdle = key.phase == .idle
        if wasIdle {
            model.cancelPlanning()
            model.prewarmPlanner()
            pressStart = .now
            startError = nil
            level = 0
            partial = ""
        }
        send(.keyDown(canCapture: !model.isPaused && VoicePermissions.allGranted))
        guard wasIdle, key.phase == .arming else { return }

        let generation = key.generation
        schedule(after: TalkGesture.holdThreshold) { $0.send(.armFired(generation: generation)) }
        schedule(after: TalkKey.maxListening) { $0.send(.maxDurationReached(generation: generation)) }
    }

    func keyUp() {
        guard let pressStart else { return }
        self.pressStart = nil
        send(.keyUp(heldFor: .now - pressStart))
    }

    /// The panic shortcut: stop listening immediately and drop the audio.
    func cancel() {
        pressStart = nil
        send(.cancel)
    }

    // MARK: - Effects

    private func send(_ event: TalkKey.Event) {
        let effects = key.handle(event)
        phase = key.phase
        if key.phase == .idle { cancelTimers() }
        for effect in effects { perform(effect) }
    }

    private func perform(_ effect: TalkKey.Effect) {
        switch effect {
        case .startCapture(let generation):
            let vocabulary = model.prepareForSpeech()
            do {
                try transcriber.start(vocabulary: vocabulary, callbacks: ListeningCallbacks(
                    level: { [weak self] value in self?.level = value },
                    partial: { [weak self] text in
                        guard let self, self.key.phase != .idle else { return }
                        self.partial = text
                    }))
            } catch {
                startError = error.localizedDescription
                send(.captureFailed(generation: generation))
            }

        case .cancelCapture:
            transcriber.cancel()

        case .finishCapture(let generation):
            Task { @MainActor in
                let result = await transcriber.finish()
                results[generation] = result
                send(.result(generation: generation))
                results[generation] = nil
            }

        case .showListening:
            hud.show()

        case .hideListening:
            hud.hide()

        case .openCommandBar:
            toggleCommandBar()

        case .explainNoCapture:
            explainNoCapture()

        case .deliver(let generation):
            guard let result = results[generation] else { return }
            Task { @MainActor in await deliver(result) }
        }
    }

    private func schedule(after delay: Duration, _ action: @escaping @MainActor (VoiceController) -> Void) {
        timers.append(Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            action(self)
        })
    }

    private func cancelTimers() {
        timers.forEach { $0.cancel() }
        timers.removeAll()
    }

    // MARK: - Steps

    private func explainNoCapture() {
        if model.isPaused {
            model.toast.show("Just Say is paused. Resume it from the menu bar.", symbol: "pause.circle.fill", tone: .warning)
        } else if !VoicePermissions.allGranted {
            askForPermissions()
        } else if let startError {
            model.toast.show(startError, symbol: "mic.slash.fill", tone: .warning)
        }
    }

    private func askForPermissions() {
        if VoicePermissions.microphone == .denied {
            model.toast.show("Allow the microphone in System Settings", symbol: "mic.slash.fill", tone: .warning)
            VoicePermissions.openMicrophoneSettings()
            return
        }
        if VoicePermissions.speechRecognition == .denied {
            model.toast.show("Allow Speech Recognition in System Settings", symbol: "mic.slash.fill", tone: .warning)
            VoicePermissions.openSpeechRecognitionSettings()
            return
        }
        Task { @MainActor in
            NSApp.activate()
            if await VoicePermissions.request() {
                model.toast.show("Ready. Hold ⌃⌥Space and speak.", symbol: "mic.fill", tone: .success)
            }
        }
    }

    private func deliver(_ result: TranscriptResult) async {
        model.noteSpeechLatency(Int(result.finalizeLatency / .milliseconds(1)), engine: transcriber.engineName)

        guard let transcript = Transcript.clean(result.text) else {
            model.toast.show(result.timedOut ? "Speech took too long. Try again." : "Didn’t hear anything",
                             symbol: "waveform.slash", tone: .neutral)
            return
        }

        // People let go of ⌃⌥Space unevenly, and a held ⌃ turns a click into a right-click.
        // Wait for the keys to come up; if they never do, don't act.
        guard await Self.waitForModifierRelease(timeout: .seconds(10)) else {
            model.toast.show("Cancelled: let go of the keys and try again", symbol: "keyboard", tone: .warning)
            return
        }

        if model.submitSpoken(transcript, confidence: result.confidence) {
            model.toast.show("“\(transcript)”", symbol: "waveform", tone: .success)
        } else if case .thinking = model.status {
            // The planner answers in the background and asks for attention only if needed.
            model.toast.show("“\(transcript)”…", symbol: "sparkles", tone: .neutral)
        } else {
            showCommandBar()
        }
    }

    private static func waitForModifierRelease(timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while Executor.modifierKeysHeld {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return true
    }
}
