// justsay-probe: reports which macOS permissions and Accessibility capabilities are
// available to the current process. It is the harness for roadmap experiment E3
// ("which permission governs reading the accessibility tree on macOS 27.3+").
//
// Run it from Terminal and the results describe Terminal's permissions; run it from
// inside the Just Say bundle (`Just Say.app/Contents/MacOS/justsay-probe`) for the app's.
// It only reads: it never clicks, types or changes anything.
//
//   justsay-probe                     # permissions and the front window's elements
//   justsay-probe --planner URL       # one request to a local planner server, from inside the
//                                     # bundle, to check the app's network rules allow it

import AppKit
import ApplicationServices
import JustSayAX
import JustSayCore
import JustSayPlanner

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

func probePlanner(_ string: String) async {
    print("planner: \(string) (bundle \(Bundle.main.bundleIdentifier ?? "none"))")
    guard let url = URL(string: string) else { print("planner: not a URL"); exit(2) }
    do {
        let backend = try LlamaServerBackend(baseURL: url)
        let screen = [UIElementInfo(id: 1, role: "AXButton", label: "Reply", frame: .zero)]
        let result = try await PlannerRunner.plan("reply to this", elements: screen, appName: "Probe", using: backend)
        print("planner: \(result.outcome) in \(result.latency)")
        print("planner raw: \(result.raw)")
    } catch {
        print("planner: failed: \(error.localizedDescription)")
        exit(1)
    }
}

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--planner"), index + 1 < arguments.count {
    await probePlanner(arguments[index + 1])
} else {
    probe()
}
