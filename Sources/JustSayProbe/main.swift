// justsay-probe: reports which macOS permissions and Accessibility capabilities are
// available to the current process. It is the harness for roadmap experiment E3
// ("which permission governs reading the accessibility tree on macOS 27.3+").
//
// Run it from Terminal and the results describe Terminal's permissions; run it from
// inside the Just Say bundle (`Just Say.app/Contents/MacOS/justsay-probe`) for the app's.
// It only reads: it never clicks, types or changes anything.

import AppKit
import ApplicationServices
import JustSayAX

@MainActor
func probe() {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    print("macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)")
    print("process: \(ProcessInfo.processInfo.processName) (\(Bundle.main.bundleIdentifier ?? "no bundle id"))")
    print("")
    print("AXIsProcessTrusted            \(AXIsProcessTrusted())")
    print("CGPreflightPostEventAccess    \(CGPreflightPostEventAccess())")
    print("CGPreflightScreenCaptureAccess \(CGPreflightScreenCaptureAccess())")
    print("CGPreflightListenEventAccess  \(CGPreflightListenEventAccess())")
    print("")

    guard let app = NSWorkspace.shared.frontmostApplication else {
        print("No frontmost app.")
        return
    }
    print("frontmost: \(app.localizedName ?? "?") [\(app.bundleIdentifier ?? "?")]")

    guard let snapshot = ScreenSnapshot.capture(app) else {
        print("AX read: failed")
        return
    }
    print("AX read: \(snapshot.elements.count) interactive elements in \(snapshot.captureTime)")
    for element in snapshot.elements.prefix(15) {
        let label = element.label.isEmpty ? "—" : element.label
        print(String(format: "  %3d  %-18@ %@", element.id, element.role as NSString, label as NSString))
    }
    if snapshot.elements.count > 15 { print("  … \(snapshot.elements.count - 15) more") }
}

MainActor.assumeIsolated { probe() }
