import AppKit
import ApplicationServices
import CoreGraphics

/// The macOS privacy permissions Just Say depends on, in one place.
///
/// Note for macOS 27.3 and later: Apple is splitting control of other apps into a new
/// "System & App Protection Override" setting. Which setting governs reading the
/// accessibility tree is still being verified (experiment E3, see ROADMAP.md), so the
/// onboarding copy here is deliberately general.
@MainActor
public enum Permissions {
    /// Can read other apps' accessibility trees and perform AX actions.
    public static var canReadScreen: Bool { AXIsProcessTrusted() }

    /// Can post synthetic mouse and keyboard events.
    public static var canControlInput: Bool { CGPreflightPostEventAccess() }

    /// Shows the system prompt for accessibility access, if it hasn't been granted.
    public static func requestScreenReading() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Shows the system prompt for posting input events, if it hasn't been granted.
    public static func requestInputControl() {
        _ = CGRequestPostEventAccess()
    }

    public static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    public static func openMicrophoneSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    private static func open(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }
}
