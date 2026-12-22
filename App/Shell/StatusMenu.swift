import AppKit
import Contracts

/// 菜单栏图标与菜单。每次打开时重新读取可用动作，不缓存状态。
@MainActor final class StatusMenu: NSObject, NSMenuDelegate {
    static let symbol = "wrench.and.screwdriver"
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let center: any CommandCenter
    /// 动作当前绑定的全局键，只用于显示。
    private let shortcut: (ActionID) -> KeyCombo?

    init(center: any CommandCenter, shortcut: @escaping (ActionID) -> KeyCombo?) {
        self.center = center; self.shortcut = shortcut
        super.init()
        item.button?.image = NSImage(systemSymbolName: Self.symbol, accessibilityDescription: "MacToolkit")
        item.button?.setAccessibilityLabel("MacToolkit 菜单")
        item.button?.toolTip = "MacToolkit"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }
    func remove() { NSStatusBar.system.removeStatusItem(item) }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let actions = center.actions(for: .empty, target: nil, from: .menu)
        let host = actions.filter { center.catalog.owner(of: $0.id) == .host }
        let sections = [
            actions.filter { center.catalog.owner(of: $0.id) != .host },
            host.filter { $0.id != "host.quit" }, host.filter { $0.id == "host.quit" },
        ]
        for section in sections where !section.isEmpty {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            section.forEach { menu.addItem(entry(for: $0)) }
        }
    }
    private func entry(for action: ActionDescriptor) -> NSMenuItem {
        let entry = NSMenuItem(title: action.title, action: #selector(run(_:)), keyEquivalent: "")
        entry.target = self
        entry.representedObject = action.id
        entry.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)
        // 只当提示显示，不写成 keyEquivalent：否则菜单打开时按下全局键会执行两次。
        if let combo = shortcut(action.id) { entry.badge = NSMenuItemBadge(string: combo.displayText) }
        return entry
    }
    @objc private func run(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? ActionID else { return }
        _ = try? center.start(Invocation(action: id, source: .menu))   // 失败由 onFailure 统一提示
    }
}
