import AppKit
import ApplicationServices
import JustSayCore

extension Executor {
    /// Arranges the focused window of the app with `processID` (the frontmost app when nil),
    /// through Accessibility. No synthetic input except the full-screen fallback.
    public static func window(_ action: WindowAction, processID: pid_t?) throws {
        guard let pid = processID ?? NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            throw ExecutionError("There’s no window in front.")
        }
        let app = AXUIElementCreateApplication(pid)
        guard let window = app.element(kAXFocusedWindowAttribute) ?? app.element(kAXMainWindowAttribute) else {
            throw ExecutionError("There’s no window in front.")
        }

        switch action {
        case .minimize:
            guard window.set(kAXMinimizedAttribute, to: kCFBooleanTrue) == .success else {
                throw ExecutionError("This window can’t be minimized.")
            }
            return
        case .fullScreen:
            let isFull = window.bool("AXFullScreen") ?? false
            if window.set("AXFullScreen", to: (!isFull) as CFBoolean) == .success { return }
            try press(KeyChord(modifiers: [.control, .command], key: "f"))
            return
        case .maximize, .leftHalf, .rightHalf, .center:
            break
        }

        // Leave full screen first; a full-screen window can't be moved.
        if window.bool("AXFullScreen") == true {
            throw ExecutionError("Leave full screen first, then try again.")
        }
        guard let current = window.frame else { throw ExecutionError("This window can’t be moved.") }
        let area = visibleArea(containing: current)

        let target: CGRect
        switch action {
        case .maximize:
            target = area
        case .leftHalf:
            target = CGRect(x: area.minX, y: area.minY, width: (area.width / 2).rounded(.down), height: area.height)
        case .rightHalf:
            let width = (area.width / 2).rounded(.down)
            target = CGRect(x: area.maxX - width, y: area.minY, width: width, height: area.height)
        case .center:
            let size = CGSize(width: min(current.width, area.width), height: min(current.height, area.height))
            target = CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                            width: size.width, height: size.height).integral
        case .minimize, .fullScreen:
            return
        }
        try setFrame(target, of: window)
    }

    /// The usable part of the screen the window is mostly on (no menu bar or Dock), in
    /// Accessibility coordinates: origin at the top-left of the primary display.
    private static func visibleArea(containing frame: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        func toAX(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
        }
        let screens = NSScreen.screens
        let best = screens.max { lhs, rhs in
            toAX(lhs.frame).intersection(frame).area < toAX(rhs.frame).intersection(frame).area
        } ?? NSScreen.main
        return toAX(best?.visibleFrame ?? .zero)
    }

    private static func setFrame(_ frame: CGRect, of window: AXUIElement) throws {
        var origin = frame.origin
        var size = frame.size
        guard let position = AXValueCreate(.cgPoint, &origin), let dimensions = AXValueCreate(.cgSize, &size) else {
            throw ExecutionError("Couldn’t move the window.")
        }
        // Move, resize, then move again: some apps clamp the size against the old position.
        let moved = window.set(kAXPositionAttribute, to: position)
        let resized = window.set(kAXSizeAttribute, to: dimensions)
        window.set(kAXPositionAttribute, to: position)
        guard moved == .success || resized == .success else {
            throw ExecutionError("This window can’t be moved or resized.")
        }
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
