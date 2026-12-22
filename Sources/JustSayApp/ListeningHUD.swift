import AppKit
import SwiftUI

/// The small pill near the bottom of the screen while the talk key is held: a live level
/// meter and the words heard so far. It never takes focus, so the app being spoken to
/// stays frontmost.
@MainActor
final class ListeningHUDController {
    private var panel: NSPanel?
    private weak var voice: VoiceController?

    func attach(_ voice: VoiceController) {
        self.voice = voice
    }

    func show() {
        guard let voice else { return }
        if panel == nil {
            let hosting = NSHostingView(rootView: ListeningHUDView(voice: voice))
            hosting.sizingOptions = []
            let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 420, height: 64),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.ignoresMouseEvents = true
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            panel.contentView = hosting
            self.panel = panel
        }
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
            let visible = screen.visibleFrame
            let size = panel.frame.size
            panel.setFrameOrigin(CGPoint(x: visible.midX - size.width / 2, y: visible.minY + 72))
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }
}

private struct ListeningHUDView: View {
    @ObservedObject var voice: VoiceController

    var body: some View {
        HStack(spacing: 14) {
            LevelMeter(level: voice.phase == .listening ? voice.level : 0,
                       working: voice.phase == .transcribing)
                .frame(width: 44, height: 28)

            Text(caption)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(voice.partial.isEmpty ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
        .frame(width: 420, height: 64)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(voice.phase == .transcribing ? "Just Say is working" : "Just Say is listening")
    }

    private var caption: String {
        if voice.phase == .transcribing { return voice.partial.isEmpty ? "One moment…" : voice.partial }
        return voice.partial.isEmpty ? "Listening… release to run" : voice.partial
    }
}

/// Five bars driven by the microphone level. Bar heights follow the voice directly rather than
/// through a decorative animation, so it reads as feedback, not ornament.
private struct LevelMeter: View {
    let level: Float
    let working: Bool

    private let weights: [CGFloat] = [0.45, 0.75, 1, 0.75, 0.45]

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            ForEach(weights.indices, id: \.self) { index in
                Capsule()
                    .fill(working ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                    .frame(width: 5, height: height(for: index))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }

    private func height(for index: Int) -> CGFloat {
        let minimum: CGFloat = 5
        let available: CGFloat = 28 - minimum
        return minimum + available * CGFloat(level) * weights[index]
    }
}
