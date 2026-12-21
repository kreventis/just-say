import AppKit
import ApplicationServices
import JustSayCore

/// A numbered picture of the frontmost window's interactive elements, taken through the
/// macOS Accessibility API. Numbers are stable for the life of one snapshot only.
@MainActor
public final class ScreenSnapshot {
    public let appName: String?
    public let bundleID: String?
    public let processID: pid_t
    public let windowFrame: CGRect?
    public let elements: [UIElementInfo]
    public let focused: UIElementInfo?
    /// How long the capture took, for the latency budget.
    public let captureTime: Duration

    private let references: [Int: AXUIElement]
    private let focusedReference: AXUIElement?

    init(appName: String?, bundleID: String?, processID: pid_t, windowFrame: CGRect?,
         elements: [UIElementInfo], references: [Int: AXUIElement],
         focused: UIElementInfo?, focusedReference: AXUIElement?, captureTime: Duration) {
        self.appName = appName
        self.bundleID = bundleID
        self.processID = processID
        self.windowFrame = windowFrame
        self.elements = elements
        self.references = references
        self.focused = focused
        self.focusedReference = focusedReference
        self.captureTime = captureTime
    }

    func reference(for id: Int) -> AXUIElement? { references[id] }

    public func element(numbered id: Int) -> UIElementInfo? { elements.first { $0.id == id } }

    /// Captures the frontmost app's focused window.
    public static func captureFrontmost(limits: Limits = .standard) -> ScreenSnapshot? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return capture(app, limits: limits)
    }

    public struct Limits: Sendable {
        public var maxElements: Int
        public var maxVisitedNodes: Int
        public var maxDepth: Int
        public var messagingTimeout: Float

        public static let standard = Limits(maxElements: 300, maxVisitedNodes: 5000, maxDepth: 60, messagingTimeout: 0.25)
    }

    public static func capture(_ app: NSRunningApplication, limits: Limits = .standard) -> ScreenSnapshot? {
        let clock = ContinuousClock()
        let start = clock.now
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, limits.messagingTimeout)

        // Electron and Chromium apps only build their full tree once an assistive client asks.
        application.set("AXManualAccessibility", to: kCFBooleanTrue)
        application.set("AXEnhancedUserInterface", to: kCFBooleanTrue)

        guard let window = application.element(kAXFocusedWindowAttribute)
            ?? application.element(kAXMainWindowAttribute)
            ?? application.elements(kAXWindowsAttribute).first
        else {
            return ScreenSnapshot(appName: app.localizedName, bundleID: app.bundleIdentifier,
                                  processID: app.processIdentifier, windowFrame: nil, elements: [],
                                  references: [:], focused: nil, focusedReference: nil,
                                  captureTime: clock.now - start)
        }

        let windowFrame = window.frame
        var found: [(frame: CGRect, reference: AXUIElement, info: UIElementInfo)] = []
        var queue: [(element: AXUIElement, depth: Int)] = [(window, 0)]
        var visited = 0
        var head = 0

        while head < queue.count, visited < limits.maxVisitedNodes, found.count < limits.maxElements {
            let (element, depth) = queue[head]
            head += 1
            visited += 1

            if let info = describe(element, within: windowFrame) {
                found.append((info.frame, element, info))
            }
            if depth < limits.maxDepth {
                for child in element.elements(kAXChildrenAttribute) {
                    queue.append((child, depth + 1))
                }
            }
        }

        // Number in reading order: rows top to bottom, then left to right.
        found.sort { lhs, rhs in
            let rowL = (lhs.frame.midY / 12).rounded(), rowR = (rhs.frame.midY / 12).rounded()
            return rowL != rowR ? rowL < rowR : lhs.frame.minX < rhs.frame.minX
        }

        var elements: [UIElementInfo] = []
        var references: [Int: AXUIElement] = [:]
        for (index, item) in found.enumerated() {
            var info = item.info
            info.id = index + 1
            elements.append(info)
            references[info.id] = item.reference
        }

        let focusedReference = application.element(kAXFocusedUIElementAttribute)
        let focused = focusedReference.flatMap { describe($0, within: nil, requireInteractive: false) }

        return ScreenSnapshot(appName: app.localizedName, bundleID: app.bundleIdentifier,
                              processID: app.processIdentifier, windowFrame: windowFrame,
                              elements: elements, references: references,
                              focused: focused, focusedReference: focusedReference,
                              captureTime: clock.now - start)
    }

    // MARK: - Describing elements

    private static let interactiveRoles: Set<String> = [
        "AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton",
        "AXTextField", "AXTextArea", "AXComboBox", "AXSlider", "AXDisclosureTriangle",
        "AXIncrementor", "AXMenuItem", "AXMenuBarItem", "AXColorWell", "AXSegmentedControl",
    ]
    /// Roles that are only interactive when they expose a press action (common on the web).
    private static let maybeInteractiveRoles: Set<String> = [
        "AXGroup", "AXStaticText", "AXImage", "AXRow", "AXCell", "AXOutlineRow", "AXListItem",
    ]

    private static func describe(_ element: AXUIElement, within bounds: CGRect?,
                                 requireInteractive: Bool = true) -> UIElementInfo? {
        guard let role = element.role else { return nil }
        if requireInteractive {
            if !interactiveRoles.contains(role) {
                guard maybeInteractiveRoles.contains(role), element.actionNames.contains(kAXPressAction) else { return nil }
            }
        }
        guard let frame = element.frame, frame.width >= 4, frame.height >= 4 else { return nil }
        if let bounds, !bounds.intersects(frame) { return nil }

        let subrole = element.subrole
        let isSecure = subrole == "AXSecureTextField"
        let label = isSecure ? "Password" : bestLabel(for: element, role: role)
        let enabled = element.bool(kAXEnabledAttribute) ?? true
        return UIElementInfo(id: 0, role: role, subrole: subrole, label: label, frame: frame,
                             isEnabled: enabled, isSecure: isSecure)
    }

    private static func bestLabel(for element: AXUIElement, role: String) -> String {
        let isTextInput = role == "AXTextField" || role == "AXTextArea" || role == "AXComboBox"
        var candidates: [String?] = [
            element.string(kAXTitleAttribute),
            element.string(kAXDescriptionAttribute),
        ]
        if isTextInput {
            candidates.append(element.string(kAXPlaceholderValueAttribute))
        } else {
            candidates.append(element.string(kAXValueAttribute))
        }
        candidates.append(element.element(kAXTitleUIElementAttribute)?.string(kAXValueAttribute))
        candidates.append(element.string(kAXHelpAttribute))
        if let label = candidates.compactMap({ $0 }).first {
            return String(label.prefix(80))
        }
        // Many web links and icon buttons only label their first text child.
        for child in element.elements(kAXChildrenAttribute).prefix(4) {
            if let text = child.string(kAXValueAttribute) ?? child.string(kAXTitleAttribute) ?? child.string(kAXDescriptionAttribute) {
                return String(text.prefix(80))
            }
        }
        return ""
    }
}
