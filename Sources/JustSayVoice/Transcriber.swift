import Foundation

/// What the speech recognizer heard for one press of the talk key.
public struct TranscriptResult: Sendable, Equatable {
    /// Empty when nothing was heard.
    public var text: String
    /// 0…1 when the engine reports it.
    public var confidence: Double?
    /// From key-up (`finish()`) to the final text: the number our latency budget cares about.
    public var finalizeLatency: Duration
    /// True when the engine ran out of time and this is its last partial result.
    public var timedOut: Bool

    public init(text: String, confidence: Double?, finalizeLatency: Duration, timedOut: Bool = false) {
        self.text = text
        self.confidence = confidence
        self.finalizeLatency = finalizeLatency
        self.timedOut = timedOut
    }
}

public struct VoiceError: LocalizedError, Sendable, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Live feedback while the key is held.
public struct ListeningCallbacks: Sendable {
    /// Microphone level, 0…1, roughly 40 times a second.
    public var level: @MainActor @Sendable (Float) -> Void
    /// The text so far. Only for showing; act on `finish()`'s result.
    public var partial: @MainActor @Sendable (String) -> Void

    public init(level: @escaping @MainActor @Sendable (Float) -> Void,
                partial: @escaping @MainActor @Sendable (String) -> Void) {
        self.level = level
        self.partial = partial
    }
}

/// A speech-to-text engine for push-to-talk: `start` on key-down, `finish` on key-up.
///
/// Every engine must run entirely on this Mac. The default is Apple's on-device recognizer,
/// which needs no download. NVIDIA Parakeet through FluidAudio (Core ML, Neural Engine) is the
/// planned default once the project builds with SwiftPM dependencies; see ARCHITECTURE.md.
@MainActor
public protocol Transcriber: AnyObject {
    /// Shown in Settings and written to the action log.
    var engineName: String { get }

    /// Starts capturing and recognizing. `vocabulary` biases recognition towards on-screen words.
    func start(vocabulary: [String], callbacks: ListeningCallbacks) throws

    /// Stops capturing and returns the final text. Never waits longer than the engine's timeout.
    func finish() async -> TranscriptResult

    /// Stops and throws away whatever was heard.
    func cancel()
}
