import AppKit
import AVFoundation
import Speech

/// Microphone and Speech Recognition access. Asked for on the first hold of the talk key,
/// never at launch.
@MainActor
public enum VoicePermissions {
    public enum State: Equatable, Sendable {
        case notAsked
        case granted
        /// Denied or restricted: only System Settings can change it now.
        case denied
    }

    public static var microphone: State {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .granted
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    public static var speechRecognition: State {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return .granted
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    public static var allGranted: Bool { microphone == .granted && speechRecognition == .granted }

    /// Shows whichever system prompts haven't been answered yet. Returns true when both are granted.
    public static func request() async -> Bool {
        if microphone == .notAsked {
            _ = await requestMicrophone()
        }
        if speechRecognition == .notAsked {
            _ = await requestSpeechRecognition()
        }
        return allGranted
    }

    public static func openMicrophoneSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    public static func openSpeechRecognitionSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")
    }

    private nonisolated static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    private nonisolated static func requestSpeechRecognition() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization(Self.authorizationHandler(continuation))
        }
    }

    private nonisolated static func authorizationHandler(_ continuation: CheckedContinuation<Bool, Never>)
        -> @Sendable (SFSpeechRecognizerAuthorizationStatus) -> Void {
        { @Sendable status in continuation.resume(returning: status == .authorized) }
    }

    private static func open(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }
}
