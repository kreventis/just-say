import AVFoundation
import Foundation
import Speech

/// Push-to-talk recognition with Apple's on-device speech recognizer.
///
/// Audio streams into the recognizer while the key is held, so on key-up only the last
/// fraction of a second is left to process. `requiresOnDeviceRecognition` is always on:
/// without it the system may send audio to Apple's servers, which Just Say never allows.
@MainActor
public final class AppleSpeechTranscriber: Transcriber {
    public let engineName = "Apple on-device speech"

    /// The longest Just Say waits for the final text after key-up.
    public var timeout: Duration = .seconds(5)

    private let recognizer: SFSpeechRecognizer?
    private let engine = AVAudioEngine()
    private var session: RecognitionSession?

    public init(locale: Locale = .current) {
        recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }

    /// Whether this Mac can recognize the current language without a network connection.
    public var isAvailableOnDevice: Bool {
        guard let recognizer else { return false }
        return recognizer.supportsOnDeviceRecognition
    }

    public var languageName: String {
        let identifier = recognizer?.locale.identifier ?? Locale.current.identifier
        return Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }

    public func start(vocabulary: [String], callbacks: ListeningCallbacks) throws {
        cancel()
        guard VoicePermissions.microphone == .granted else {
            throw VoiceError("Just Say needs the microphone. Open Permissions from the menu bar.")
        }
        guard VoicePermissions.speechRecognition == .granted else {
            throw VoiceError("Just Say needs Speech Recognition. Open Permissions from the menu bar.")
        }
        guard let recognizer, recognizer.isAvailable else {
            throw VoiceError("Speech recognition isn’t available right now.")
        }
        guard recognizer.supportsOnDeviceRecognition else {
            throw VoiceError("On-device speech isn’t installed for \(languageName). Turn on Dictation in System Settings › Keyboard to download it.")
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = false
        request.taskHint = .search
        request.contextualStrings = vocabulary

        let session = RecognitionSession(request: request)
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw VoiceError("No microphone is connected.")
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format,
                         block: Self.makeTapBlock(session: session, level: callbacks.level))
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw VoiceError("Couldn’t start the microphone: \(error.localizedDescription)")
        }

        session.task = recognizer.recognitionTask(with: request,
                                                  resultHandler: Self.makeResultHandler(session: session,
                                                                                        partial: callbacks.partial))
        self.session = session
    }

    public func finish() async -> TranscriptResult {
        let started = ContinuousClock.now
        guard let session else {
            return TranscriptResult(text: "", confidence: nil, finalizeLatency: .zero)
        }
        self.session = nil
        stopAudio()
        session.request.endAudio()

        let timeout = self.timeout
        let outcome = await session.waitForFinal(timeout: timeout)
        session.task?.cancel()
        return TranscriptResult(text: outcome.text, confidence: outcome.confidence,
                                finalizeLatency: ContinuousClock.now - started, timedOut: outcome.timedOut)
    }

    public func cancel() {
        guard let session else { return }
        self.session = nil
        stopAudio()
        session.task?.cancel()
        session.resolve(timedOut: false)
    }

    private func stopAudio() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
    }

    // These are built outside the main actor on purpose: the audio tap and the recognizer's
    // callback run on background threads, and a closure formed inside a @MainActor method
    // would inherit main-actor isolation and trap when called there.

    private nonisolated static func makeTapBlock(session: RecognitionSession,
                                                 level: @escaping @MainActor @Sendable (Float) -> Void)
        -> AVAudioNodeTapBlock {
        { @Sendable buffer, _ in
            session.request.append(buffer)
            let value = Self.rms(buffer)
            Task { @MainActor in level(value) }
        }
    }

    private nonisolated static func makeResultHandler(session: RecognitionSession,
                                                      partial: @escaping @MainActor @Sendable (String) -> Void)
        -> @Sendable (SFSpeechRecognitionResult?, Error?) -> Void {
        { @Sendable result, error in
            if let result {
                let text = result.bestTranscription.formattedString
                let confidences = result.bestTranscription.segments.map { Double($0.confidence) }
                // Partial results report zero confidence; only final ones carry a real value.
                let confidence = confidences.isEmpty || confidences.allSatisfy({ $0 == 0 })
                    ? nil : confidences.reduce(0, +) / Double(confidences.count)
                session.update(text: text, confidence: confidence)
                Task { @MainActor in partial(text) }
                if result.isFinal { session.resolve(timedOut: false) }
            }
            if error != nil {
                // "No speech detected" and cancellation both end here; keep whatever we heard.
                session.resolve(timedOut: false)
            }
        }
    }

    private nonisolated static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let count = Int(buffer.frameLength)
        var sum: Float = 0
        for index in 0..<count { sum += channel[index] * channel[index] }
        let rms = (sum / Float(count)).squareRoot()
        // Map roughly -50 dB…0 dB onto 0…1 so normal speech fills the meter.
        let decibels = 20 * log10(max(rms, 0.000_01))
        return min(1, max(0, (decibels + 50) / 50))
    }
}

/// State shared between the main actor, the audio thread and the recognizer's callback queue.
private final class RecognitionSession: @unchecked Sendable {
    struct Outcome: Sendable {
        var text: String
        var confidence: Double?
        var timedOut: Bool
    }

    // The request is safe to append to from the audio thread; Apple's own samples do so.
    let request: SFSpeechAudioBufferRecognitionRequest
    var task: SFSpeechRecognitionTask? {
        get { lock.withLock { _task } }
        set { lock.withLock { _task = newValue } }
    }

    private let lock = NSLock()
    private var _task: SFSpeechRecognitionTask?
    private var text = ""
    private var confidence: Double?
    private var resolved = false
    private var timedOut = false
    private var continuation: CheckedContinuation<Outcome, Never>?

    init(request: SFSpeechAudioBufferRecognitionRequest) {
        self.request = request
    }

    func update(text: String, confidence: Double?) {
        lock.withLock {
            guard !resolved else { return }
            self.text = text
            if confidence != nil { self.confidence = confidence }
        }
    }

    /// Ends the session once; later calls do nothing.
    func resolve(timedOut: Bool) {
        let (continuation, outcome): (CheckedContinuation<Outcome, Never>?, Outcome) = lock.withLock {
            if !resolved {
                resolved = true
                self.timedOut = timedOut
            }
            let outcome = Outcome(text: text, confidence: confidence, timedOut: self.timedOut)
            let continuation = self.continuation
            self.continuation = nil
            return (continuation, outcome)
        }
        continuation?.resume(returning: outcome)
    }

    func waitForFinal(timeout: Duration) async -> Outcome {
        let timer = Task {
            try? await Task.sleep(for: timeout)
            if !Task.isCancelled { self.resolve(timedOut: true) }
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { continuation in
            let ready: Outcome? = lock.withLock {
                if resolved { return Outcome(text: text, confidence: confidence, timedOut: timedOut) }
                self.continuation = continuation
                return nil
            }
            if let ready { continuation.resume(returning: ready) }
        }
    }
}
