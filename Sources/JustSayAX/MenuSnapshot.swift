import AppKit
import ApplicationServices
import JustSayCore

/// The front app's menu bar commands as numbered elements, so the planner can use any
/// command an app offers ("Format › Bold", "Window › Minimize", "File › Export as PDF…").
///
/// Menu items get numbers from `firstID` up, apart from the window's overlay numbers, and are
/// never drawn on screen. The Apple menu (Shut Down, Log Out, …) is always left out.
@MainActor
public final class MenuSnapshot {
    public static let firstID = 1001

    public let items: [UIElementInfo]
    public let captureTime: Duration
    private let references: [Int: AXUIElement]

    init(items: [UIElementInfo], references: [Int: AXUIElement], captureTime: Duration) {
        self.items = items
        self.references = references
        self.captureTime = captureTime
    }

    func reference(for id: Int) -> AXUIElement? { references[id] }

    /// Reads enabled menu items, one submenu level deep, up to `limit` items.
    public static func capture(processID: pid_t, limit: Int = 150) -> MenuSnapshot {
        let clock = ContinuousClock()
        let start = clock.now
        let app = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(app, 0.25)

        var items: [UIElementInfo] = []
        var references: [Int: AXUIElement] = [:]
        func add(_ element: AXUIElement, path: [String]) {
            guard items.count < limit else { return }
            let id = firstID + items.count
            items.append(UIElementInfo(id: id, role: "AXMenuItem", label: path.joined(separator: " › "),
                                       frame: .zero, isEnabled: true))
            references[id] = element
        }

        let topLevel = app.element(kAXMenuBarAttribute)?.elements(kAXChildrenAttribute) ?? []
        // The first menu is the Apple menu: system-wide power and account commands. Never offered.
        for barItem in topLevel.dropFirst() {
            guard let menuTitle = barItem.string(kAXTitleAttribute) else { continue }
            for menu in barItem.elements(kAXChildrenAttribute) {
                for item in menu.elements(kAXChildrenAttribute) {
                    guard let title = item.string(kAXTitleAttribute), item.bool(kAXEnabledAttribute) != false else { continue }
                    let submenu = item.elements(kAXChildrenAttribute).first
                    if let submenu {
                        for subitem in submenu.elements(kAXChildrenAttribute) {
                            guard let subtitle = subitem.string(kAXTitleAttribute),
                                  subitem.bool(kAXEnabledAttribute) != false else { continue }
                            add(subitem, path: [menuTitle, title, subtitle])
                        }
                    } else {
                        add(item, path: [menuTitle, title])
                    }
                }
            }
        }
        return MenuSnapshot(items: items, references: references, captureTime: clock.now - start)
    }
}

extension Executor {
    /// Chooses a menu item from a menu snapshot. Accessibility only: menu items have no
    /// on-screen position to click, so there is no mouse fallback.
    public static func chooseMenuItem(_ info: UIElementInfo, in menus: MenuSnapshot) throws {
        guard let reference = menus.reference(for: info.id) else {
            throw ExecutionError("That menu command is no longer available.")
        }
        guard reference.perform(kAXPressAction) == .success else {
            throw ExecutionError("Couldn’t choose “\(info.label)”.")
        }
    }
}
