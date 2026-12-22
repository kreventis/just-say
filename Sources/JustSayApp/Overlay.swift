import AppKit
import JustSayCore
import SwiftUI

/// Draws numbered badges over clickable elements, one click-through window per display.
@MainActor
final class OverlayController {
    private var windows: [NSWindow] = []

    func show(_ elements: [UIElementInfo], highlighting highlighted: Set<Int> = []) {
        hide()
        guard let primary = NSScreen.screens.first else { return }
        let primaryHeight = primary.frame.height

        for screen in NSScreen.screens {
            // The screen's top-left corner in the Accessibility coordinate space.
            let origin = CGPoint(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY)
            let bounds = CGRect(origin: origin, size: screen.frame.size)
            let badges = elements.compactMap { element -> Badge? in
                guard bounds.intersects(element.frame) else { return nil }
                return Badge(id: element.id,
                             frame: element.frame.offsetBy(dx: -origin.x, dy: -origin.y),
                             highlighted: highlighted.contains(element.id))
            }
            guard !badges.isEmpty else { continue }

            let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.level = .statusBar
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            let hosting = NSHostingView(rootView: OverlayView(badges: badges))
            hosting.sizingOptions = []
            window.contentView = hosting
            window.setFrame(screen.frame, display: false)
            fadeIn(window)
            windows.append(window)
        }
    }

    func hide() {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }

    /// A short ease-out fade, skipped when Reduce Motion is on.
    private func fadeIn(_ window: NSWindow) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window.orderFrontRegardless()
            return
        }
        window.alphaValue = 0
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 1
        }
    }
}

struct Badge: Identifiable {
    let id: Int
    let frame: CGRect
    let highlighted: Bool
}

private struct OverlayView: View {
    let badges: [Badge]

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(badges) { badge in
                let tint = badge.highlighted ? Color.orange : Color.accentColor
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(tint.opacity(badge.highlighted ? 0.9 : 0.5), lineWidth: badge.highlighted ? 2 : 1)
                    .frame(width: badge.frame.width, height: badge.frame.height)
                    .offset(x: badge.frame.minX, y: badge.frame.minY)

                Text(String(badge.id))
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(tint.gradient, in: Capsule())
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                    .offset(x: max(0, badge.frame.minX - 6), y: max(0, badge.frame.minY - 8))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// A brief, non-interactive message at the top of the screen, like the system volume HUD.
@MainActor
final class ToastController {
    enum Tone { case neutral, success, warning }

    private var window: NSPanel?
    private var hideTask: Task<Void, Never>?

    func show(_ message: String, symbol: String, tone: Tone) {
        hideTask?.cancel()
        window?.orderOut(nil)

        let view = ToastView(message: message, symbol: symbol, tone: tone)
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        hosting.sizingOptions = []
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.contentView = hosting

        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            panel.setFrameOrigin(CGPoint(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 24))
        }
        panel.orderFrontRegardless()
        window = panel

        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.window?.orderOut(nil)
            self?.window = nil
        }
    }
}

private struct ToastView: View {
    let message: String
    let symbol: String
    let tone: ToastController.Tone

    var body: some View {
        Label {
            Text(message).font(.body.weight(.medium))
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        .padding(8)
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        switch tone {
        case .neutral: return .secondary
        case .success: return .green
        case .warning: return .orange
        }
    }
}
