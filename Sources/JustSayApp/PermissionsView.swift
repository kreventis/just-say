import AppKit
import Combine
import JustSayAX
import JustSayVoice
import SwiftUI

/// First-run setup. Explains each permission in plain words before macOS asks for it.
struct PermissionsView: View {
    @ObservedObject var model: AppModel
    var onDone: () -> Void

    private let refresh = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    @StateObject private var voice = VoiceAccess()

    private var voiceGranted: Bool { voice.granted }

    private func requestVoice() {
        if VoicePermissions.microphone == .denied {
            VoicePermissions.openMicrophoneSettings()
        } else if VoicePermissions.speechRecognition == .denied {
            VoicePermissions.openSpeechRecognitionSettings()
        } else {
            Task { _ = await VoicePermissions.request(); voice.refresh() }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 16) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to Just Say")
                        .font(.title.weight(.semibold))
                    Text("Say what you want, and your Mac does it.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 0) {
                PermissionRow(
                    symbol: "eye",
                    title: "Read the screen",
                    detail: "Lets Just Say see the buttons and fields in your apps, so it can number them and find “Send”.",
                    granted: model.canReadScreen,
                    action: {
                        Permissions.requestScreenReading()
                        Permissions.openAccessibilitySettings()
                    })
                Divider().padding(.leading, 52)
                PermissionRow(
                    symbol: "cursorarrow.click.2",
                    title: "Control the mouse and keyboard",
                    detail: "Lets Just Say click, scroll and type for you. It asks first before anything that sends or deletes.",
                    granted: model.canControlInput,
                    action: {
                        Permissions.requestInputControl()
                        Permissions.openAccessibilitySettings()
                    })
                Divider().padding(.leading, 52)
                PermissionRow(
                    symbol: "mic",
                    title: "Microphone and speech",
                    detail: "Lets you hold ⌃⌥Space and speak. Just Say listens only while you hold the keys, and speech is recognized on this Mac.",
                    granted: voiceGranted,
                    action: requestVoice)
            }
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(alignment: .center) {
                Label("Nothing you say, type or see leaves this Mac.", systemImage: "lock.shield")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(model.hasAllPermissions ? "Start Using Just Say" : "Later") { onDone() }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .disabled(false)
            }
        }
        .padding(28)
        .frame(width: 560)
        .onReceive(refresh) { _ in
            model.refreshPermissions()
            voice.refresh()
        }
    }
}

private struct PermissionRow: View {
    let symbol: String
    let title: String
    let detail: String
    /// nil means "not needed yet".
    let granted: Bool?
    let action: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 20))
                .foregroundStyle(.tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            status
        }
        .padding(16)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var status: some View {
        switch granted {
        case .some(true):
            Label("Allowed", systemImage: "checkmark.circle.fill")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(.green)
                .font(.callout.weight(.medium))
        case .some(false):
            if let action {
                Button("Allow…", action: action)
            }
        case .none:
            Text("Next release")
                .font(.callout)
                .foregroundStyle(.tertiary)
        }
    }
}

/// Voice permission state for the onboarding view; polled because macOS sends no notification.
@MainActor
final class VoiceAccess: ObservableObject {
    @Published private(set) var granted = VoicePermissions.allGranted
    func refresh() {
        let now = VoicePermissions.allGranted
        if now != granted { granted = now }
    }
}

/// Hosts the permissions view in a regular window (the app itself has no Dock icon).
@MainActor
final class PermissionsWindowController {
    private var window: NSWindow?
    private let model: AppModel

    init(model: AppModel) { self.model = model }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: PermissionsView(model: model) { [weak self] in self?.close() })
            let window = NSWindow(contentViewController: hosting)
            window.title = "Just Say"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }
}
