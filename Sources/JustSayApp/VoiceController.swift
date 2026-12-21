import AppKit
import Combine
import JustSayCore
import JustSayVoice

/// Hold-to-talk on ⌃⌥Space.
///
/// Key-down starts the microphone and looks at the screen straight away, so the first word
/// isn't lost and the vocabulary is ready. If the key comes up within `TalkGesture.holdThreshold`
/// it was a tap: the audio is thrown away and the command bar opens, as before. Otherwise the
/// final transcript goes through `AppModel.submitSpoken`, the same path typed commands take.
@MainActor
final class VoiceController: ObservableObject {
    enum Phase: Equatable {
        case idle
        /// Key down, not yet long enough to count as talking.
        case arming
        case listening
        case transcribing
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var level: Float = 0
    @Published private(set) var partial = ""

    private let model: AppModel
    private let transcriber: any Transcriber
    private let hud: ListeningHUDController
    private var pressStart: ContinuousClock.Instant?
    private var armTask: Task<Void, Never>?
    private var isCapturing = false
    private var startError: String?

    /// Called when a spoken command needs the user's eyes: a question to confirm, or a problem.
    var showCommandBar: () -> Void = {}

    init(model: AppModel, transcriber: any Transcriber = AppleSpeechTranscriber()) {
        self.model = model
        self.transcriber = transcriber
        hud = ListeningHUDController()
        hud.attach(self)
    }

    var engineName: String { transcriber.engineName }

    // MARK: - Talk key

    func keyDown() {
        // A press while the last command is still being transcribed is ignored, key-up too.
        guard phase == .idle else { return }
        pressStart = .now
        phase = .arming
        level = 0
        partial = ""
        startError = nil
        isCapturing = false

        if !model.isPaused && VoicePermissions.allGranted {
            let vocabulary = model.prepareForSpeech()
            do {
                try transcriber.start(vocabulary: vocabulary, callbacks: ListeningCallbacks(
                    level: { [weak self] value in self?.level = value },
                    partial: { [weak self] text in
                        guard let self, self.phase == .listening else { return }
                        self.partial = text
                    }))
                isCapturing = true
            } catch {
                startError = error.localizedDescription
            }
        }

        armTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: TalkGesture.holdThreshold)
            guard !Task.isCancelled else { return }
            self?.becameHold()
        }
    }

    /// Returns `.tap` when the press was a tap, so the caller can open the command bar.
    func keyUp() -> TalkGesture? {
        guard let pressStart, phase == .arming || phase == .listening else { return nil }
        self.pressStart = nil
        armTask?.cancel()
        armTask = nil

        let gesture = TalkGesture.classify(heldFor: .now - pressStart)
        guard gesture == .hold, phase == .listening, isCapturing else {
            if isCapturing { transcriber.cancel() }
            isCapturing = false
            phase = .idle
            hud.hide()
            return gesture
        }

        phase = .transcribing
        isCapturing = false
        Task { @MainActor in
            let result = await transcriber.finish()
            handle(result)
        }
        return .hold
    }

    /// The panic shortcut: stop listening immediately and drop the audio.
    func cancel() {
        armTask?.cancel()
        armTask = nil
        pressStart = nil
        if isCapturing { transcriber.cancel() }
        isCapturing = false
        phase = .idle
        hud.hide()
    }

    // MARK: - Steps

    private func becameHold() {
        guard phase == .arming else { return }
        if model.isPaused {
            phase = .idle
            pressStart = nil
            model.toast.show("Just Say is paused. Resume it from the menu bar.", symbol: "pause.circle.fill", tone: .warning)
            return
        }
        if !VoicePermissions.allGranted {
            phase = .idle
            pressStart = nil
            askForPermissions()
            return
        }
        if let startError {
            phase = .idle
            pressStart = nil
            model.toast.show(startError, symbol: "mic.slash.fill", tone: .warning)
            return
        }
        phase = .listening
        hud.show()
    }

    private func askForPermissions() {
        let deniedBefore = VoicePermissions.microphone == .denied || VoicePermissions.speechRecognition == .denied
        if deniedBefore {
            model.toast.show("Allow Microphone and Speech Recognition in System Settings", symbol: "mic.slash.fill", tone: .warning)
            if VoicePermissions.microphone == .denied {
                VoicePermissions.openMicrophoneSettings()
            } else {
                VoicePermissions.openSpeechRecognitionSettings()
            }
            return
        }
        Task { @MainActor in
            NSApp.activate()
            if await VoicePermissions.request() {
                model.toast.show("Ready. Hold ⌃⌥Space and speak.", symbol: "mic.fill", tone: .success)
            }
        }
    }

    private func handle(_ result: TranscriptResult) {
        phase = .idle
        hud.hide()
        let milliseconds = Int(result.finalizeLatency / .milliseconds(1))

        guard let transcript = Transcript.clean(result.text) else {
            model.toast.show(result.timedOut ? "Speech took too long. Try again." : "Didn’t hear anything",
                             symbol: "waveform.slash", tone: .neutral)
            return
        }

        let ran = model.submitSpoken(transcript, confidence: result.confidence)
        if ran {
            if case .failed = model.status { return }
            model.toast.show("“\(transcript)”", symbol: "waveform", tone: .success)
        } else {
            showCommandBar()
        }
        model.noteSpeechLatency(milliseconds, engine: transcriber.engineName)
    }
}
