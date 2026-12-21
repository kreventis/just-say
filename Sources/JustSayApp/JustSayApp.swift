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

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No Dock icon, even when run outside an app bundle during development.
        NSApp.setActivationPolicy(.accessory)

        model.hideCommandBar = { [weak self] in self?.commandBar.hide() }

        let hotKeys = HotKeyCenter.shared
        hotKeys.register(.commandBar) { [weak self] pressed in
            if pressed { self?.commandBar.toggle() }
        }
        hotKeys.register(.numbers) { [weak self] pressed in
            if pressed { self?.model.toggleNumbers() }
        }
        hotKeys.register(.panic) { [weak self] pressed in
            if pressed { self?.model.panic() }
        }

        if !model.hasAllPermissions {
            permissions.show()
        }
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
        Button("Open Command Bar") { delegate.commandBar.show() }
            .keyboardShortcut(.space, modifiers: [.control, .option])
        Button(model.numbersVisible ? "Hide Numbers" : "Show Numbers") { model.toggleNumbers() }
            .keyboardShortcut("n", modifiers: [.control, .option])

        Divider()

        Button(model.isPaused ? "Resume Just Say" : "Pause Just Say") { model.togglePause() }
            .keyboardShortcut(.escape, modifiers: [.control, .option])

        Divider()

        Button(model.hasAllPermissions ? "Permissions…" : "Finish Setup…") { delegate.permissions.show() }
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
