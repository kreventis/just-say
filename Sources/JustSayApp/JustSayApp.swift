import AppKit
import JustSayCore
import SwiftUI

@main
struct JustSayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: delegate.model, delegate: delegate)
        } label: {
            MenuBarIcon(model: delegate.model)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private(set) lazy var commandBar = CommandBarController(model: model)
    private(set) lazy var permissions = PermissionsWindowController(model: model)
    private(set) lazy var voice = VoiceController(model: model)

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No Dock icon, even when run outside an app bundle during development.
        NSApp.setActivationPolicy(.accessory)

        model.hideCommandBar = { [weak self] in self?.commandBar.hide() }

        let hotKeys = HotKeyCenter.shared
        voice.showCommandBar = { [weak self] in self?.commandBar.show(keepingStatus: true) }
        voice.toggleCommandBar = { [weak self] in self?.commandBar.toggle() }
        model.willPause = { [weak self] in self?.voice.cancel() }
        model.requestAttention = { [weak self] in self?.commandBar.show(keepingStatus: true) }

        // Tap ⌃⌥Space to type, hold it to talk.
        hotKeys.register(.commandBar) { [weak self] pressed in
            guard let self else { return }
            pressed ? voice.keyDown() : voice.keyUp()
        }
        hotKeys.register(.numbers) { [weak self] pressed in
            if pressed { self?.model.toggleNumbers() }
        }
        hotKeys.register(.panic) { [weak self] pressed in
            guard pressed, let self else { return }
            model.panic()
        }

        if !model.hasAllPermissions {
            permissions.show()
        }
    }

    /// Opening Just Say again (Finder, Spotlight, `open`) shows a window, because the menu bar
    /// icon can be hidden behind the notch or by System Settings › Menu Bar.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        model.refreshPermissions()
        if model.hasAllPermissions {
            commandBar.show()
        } else {
            permissions.show()
        }
        return false
    }
}

private struct MenuBarIcon: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Image(systemName: model.isPaused ? "pause.circle" : "waveform")
            .accessibilityLabel(model.isPaused ? "Just Say, paused" : "Just Say")
    }
}

private struct MenuContent: View {
    @ObservedObject var model: AppModel
    let delegate: AppDelegate

    var body: some View {
        Text("Hold ⌃⌥Space to talk, tap it to type")
        Button("Open Command Bar") { delegate.commandBar.show() }
            .keyboardShortcut(.space, modifiers: [.control, .option])
        Button(model.numbersVisible ? "Hide Numbers" : "Show Numbers") { model.toggleNumbers() }
            .keyboardShortcut("n", modifiers: [.control, .option])

        Divider()

        Button(model.isPaused ? "Resume Just Say" : "Pause Just Say") { model.togglePause() }
            .keyboardShortcut(.escape, modifiers: [.control, .option])

        Divider()

        Button(model.hasAllPermissions ? "Permissions…" : "Finish Setup…") { delegate.permissions.show() }
        Text(model.planner.map { "Understands anything: \($0.name)" } ?? "Built-in commands only (turn on Apple Intelligence for more)")
        if let latency = model.lastSpeechLatency {
            Text("Last speech: \(latency)")
        }
        Button("Show Action Log") {
            NSWorkspace.shared.activateFileViewerSelecting([ActionLog.defaultURL])
        }

        Divider()

        Button("About Just Say") {
            NSApp.activate()
            NSApp.orderFrontStandardAboutPanel(options: [
                .applicationName: "Just Say",
                .credits: NSAttributedString(string: "Open source, on-device voice control for your Mac.\nApache License 2.0 · Kreventis"),
            ])
        }
        Button("Quit Just Say") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
