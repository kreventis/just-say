import Foundation

/// The talk key's behaviour as a pure state machine: events in, effects out.
///
/// `VoiceController` in the app performs the effects (starting the microphone, showing the
/// listening pill). Keeping the decisions here means every edge case — a tap, a hold that
/// never sees key-up, a panic mid-transcription, a stale result — is unit-tested.
public struct TalkKey: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case idle
        /// Key down, not yet long enough to count as talking.
        case arming
        case listening
        /// Key up; waiting for the final text.
        case transcribing
    }

    public enum Event: Sendable, Equatable {
        /// - Parameter canCapture: permissions granted and Just Say not paused.
        case keyDown(canCapture: Bool)
        /// The microphone couldn't start for this press.
        case captureFailed(generation: Int)
        /// `TalkGesture.holdThreshold` passed since key-down.
        case armFired(generation: Int)
        case keyUp(heldFor: Duration)
        /// `maxListening` passed: stop listening even if key-up never arrives.
        case maxDurationReached(generation: Int)
        /// The transcriber returned the final text for a press.
        case result(generation: Int)
        /// Panic shortcut, sleep, or anything else that must silence the microphone now.
        case cancel
    }

    public enum Effect: Sendable, Equatable {
        case startCapture(generation: Int)
        case cancelCapture
        case finishCapture(generation: Int)
        case showListening
        case hideListening
        case openCommandBar
        /// A hold happened but nothing was captured (paused, no permission, mic error): say why.
        case explainNoCapture
        /// Run the result of this press.
        case deliver(generation: Int)
    }

    /// The longest Just Say keeps the microphone open for one press.
    public static let maxListening: Duration = .seconds(30)

    public private(set) var phase: Phase = .idle
    /// Identifies the current press. Results and timers from older presses are ignored.
    public private(set) var generation = 0
    public private(set) var isCapturing = false

    public init() {}

    public mutating func handle(_ event: Event) -> [Effect] {
        switch event {
        case .keyDown(let canCapture):
            // A press while the last one is still being transcribed is ignored.
            guard phase == .idle else { return [] }
            generation += 1
            phase = .arming
            isCapturing = canCapture
            return canCapture ? [.startCapture(generation: generation)] : []

        case .captureFailed(let id):
            if id == generation { isCapturing = false }
            return []

        case .armFired(let id):
            guard id == generation, phase == .arming else { return [] }
            return becomeHold()

        case .keyUp(let duration):
            switch phase {
            case .arming:
                if TalkGesture.classify(heldFor: duration) == .tap {
                    let cancel: [Effect] = isCapturing ? [.cancelCapture] : []
                    isCapturing = false
                    phase = .idle
                    return cancel + [.openCommandBar]
                }
                // Key-up beat the arm timer by a hair: treat it as a hold that just ended.
                let effects = becomeHold()
                return phase == .listening ? effects + finish() : effects
            case .listening:
                return finish()
            case .idle, .transcribing:
                return []
            }

        case .maxDurationReached(let id):
            guard id == generation, phase == .listening else { return [] }
            return finish()

        case .result(let id):
            guard id == generation, phase == .transcribing else { return [] }
            phase = .idle
            return [.hideListening, .deliver(generation: id)]

        case .cancel:
            let wasActive = phase != .idle
            let effects: [Effect] = (isCapturing ? [.cancelCapture] : []) + (wasActive ? [.hideListening] : [])
            isCapturing = false
            phase = .idle
            // Invalidate anything still in flight for the cancelled press.
            if wasActive { generation += 1 }
            return effects
        }
    }

    private mutating func becomeHold() -> [Effect] {
        guard isCapturing else {
            phase = .idle
            return [.explainNoCapture]
        }
        phase = .listening
        return [.showListening]
    }

    private mutating func finish() -> [Effect] {
        phase = .transcribing
        isCapturing = false
        return [.finishCapture(generation: generation)]
    }
}
