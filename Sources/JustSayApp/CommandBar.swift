import AppKit
import Combine
import SwiftUI

/// A Spotlight-style floating panel. It is non-activating, so the app the user was
/// working in stays frontmost and receives Just Say's clicks and keystrokes.
@MainActor
final class CommandBarController {
    private let panel: CommandPanel
    private let model: AppModel
    private let draft = CommandDraft()
    private var resizeScheduled = false
    private var subscriptions: Set<AnyCancellable> = []

    init(model: AppModel) {
        self.model = model
        panel = CommandPanel(rootView: CommandBarView(model: model, draft: draft))
        panel.onCancel = { [weak self] in self?.cancel() }
        panel.onResignKey = { [weak self] in self?.hide() }
        // The panel is sized here, once per change, after SwiftUI has applied it. Letting the
        // hosting controller size the window itself fed window size and layout back into each
        // other until the stack overflowed (seen with the planner's status row).
        Publishers.Merge(model.objectWillChange, draft.objectWillChange)
            .sink { [weak self] _ in self?.scheduleResize() }
            .store(in: &subscriptions)
    }

    private func scheduleResize() {
        guard !resizeScheduled else { return }
        resizeScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            resizeScheduled = false
            panel.fitToContent()
        }
    }

    var isVisible: Bool { panel.isVisible }

    func toggle() {
        isVisible ? hide() : show()
    }

    /// - Parameter keepingStatus: true when a spoken command opens the bar to show its result.
    func show(keepingStatus: Bool = false) {
        model.commandBarWillOpen(keepingStatus: keepingStatus)
        panel.fitToContent()
        position()
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        model.commandBarDidClose()
    }

    private func cancel() {
        if model.pending != nil {
            model.cancelPending()
        } else {
            hide()
        }
    }

    /// Centered horizontally, a little above the middle, on the screen with the mouse.
    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        let origin = CGPoint(x: visible.midX - size.width / 2, y: visible.minY + visible.height * 0.68 - size.height / 2)
        panel.setFrameOrigin(origin)
    }
}

final class CommandPanel: NSPanel {
    var onCancel: () -> Void = {}
    var onResignKey: () -> Void = {}

    init(rootView: some View) {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 640, height: 76),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        contentView = hosting
    }

    /// Resizes the panel to its content, keeping the top edge where it is.
    func fitToContent() {
        guard let content = contentView else { return }
        content.layoutSubtreeIfNeeded()
        let fitting = content.fittingSize
        let height = min(max(fitting.height.rounded(.up), 60), 600)
        guard abs(frame.height - height) >= 1 else { return }
        var newFrame = frame
        newFrame.origin.y += frame.height - height
        newFrame.size = CGSize(width: 640, height: height)
        setFrame(newFrame, display: true, animate: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) { onCancel() }

    override func resignKey() {
        super.resignKey()
        onResignKey()
    }
}

/// The text being typed. Kept outside the view so it survives the panel hiding.
@MainActor
final class CommandDraft: ObservableObject {
    @Published var text = ""
}

struct CommandBarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var draft: CommandDraft
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: model.isPaused ? "pause.circle.fill" : "waveform")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(model.isPaused ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint))
                    .frame(width: 28)
                    .accessibilityHidden(true)

                TextField("Say what you want to do", text: $draft.text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22))
                    .focused($fieldFocused)
                    .onSubmit(submit)
                    .accessibilityLabel("Command")

                if model.isPaused {
                    Text("Paused")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            if model.status != .idle {
                Divider().padding(.horizontal, 12)
                StatusRow(model: model)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            } else if draft.text.isEmpty {
                Divider().padding(.horizontal, 12)
                HintRow()
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
            }
        }
        .frame(width: 640)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        }
        .onChange(of: model.presentation) {
            draft.text = ""
            fieldFocused = true
        }
        .onAppear { fieldFocused = true }
    }

    private func submit() {
        let utterance = draft.text
        if model.submit(utterance) {
            draft.text = ""
        } else if model.pending == nil, case .notUnderstood = model.status {
            // Keep the text so it can be corrected.
        } else if case .thinking = model.status {
            // Keep it visible while the planner works.
        } else {
            draft.text = ""
        }
    }
}

private struct HintRow: View {
    var body: some View {
        HStack(spacing: 6) {
            Text("Try")
                .foregroundStyle(.secondary)
            ForEach(["show numbers", "click 12", "open Safari", "scroll down", "type hello"], id: \.self) { hint in
                Text(hint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
            Spacer(minLength: 0)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

private struct StatusRow: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(message)
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if model.pending != nil {
                Button("Cancel") { model.cancelPending() }
                    .keyboardShortcut(.cancelAction)
                Button("Confirm") { model.confirmPending() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .font(.body)
        .accessibilityElement(children: .contain)
    }

    private var message: String {
        switch model.status {
        case .idle: return ""
        case .done(let text), .needsConfirmation(let text), .refused(let text),
             .notUnderstood(let text), .failed(let text), .thinking(let text):
            return text
        }
    }

    private var symbol: String {
        switch model.status {
        case .idle, .done: return "checkmark.circle.fill"
        case .needsConfirmation: return "exclamationmark.triangle.fill"
        case .refused: return "hand.raised.fill"
        case .notUnderstood: return "questionmark.circle.fill"
        case .failed: return "xmark.octagon.fill"
        case .thinking: return "sparkles"
        }
    }

    private var tint: Color {
        switch model.status {
        case .idle, .done: return .green
        case .needsConfirmation: return .orange
        case .refused, .failed: return .red
        case .notUnderstood, .thinking: return .secondary
        }
    }
}
