import AppKit
import Contracts

/// 菜单栏图标与菜单。每次打开时重新读取会话与可用动作，不缓存状态。
@MainActor final class StatusMenu: NSObject, NSMenuDelegate {
    static let symbol = "wrench.and.screwdriver"
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let center: any CommandCenter
    /// 动作当前绑定的全局键，只用于显示。
    private let shortcut: (ActionID) -> KeyCombo?

    /// 放在最上面的一行说明，如恢复模式；没有就不显示。
    private let notice: String?

    init(center: any CommandCenter, shortcut: @escaping (ActionID) -> KeyCombo?, notice: String? = nil) {
        self.center = center; self.shortcut = shortcut; self.notice = notice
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
        let active = center.sessions.filter { !$0.action.controls.isEmpty }
        let sections = [
            notice.map { [.sectionHeader(title: $0)] } ?? [],
            active.isEmpty ? [] : [.sectionHeader(title: "正在进行")] + active.flatMap(entries(for:)),
            actions.filter { center.catalog.owner(of: $0.id) != .host }.map(entry(for:)),
            host.filter { $0.id != "host.quit" }.map(entry(for:)), host.filter { $0.id == "host.quit" }.map(entry(for:)),
        ]
        for section in sections where !section.isEmpty {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            section.forEach(menu.addItem)
        }
    }
    /// 活动任务：一行状态，下面是它支持的控制。每一项都认准会话编号，菜单开着时会话换了也不会停错。
    private func entries(for session: Session) -> [NSMenuItem] {
        let id = session.id, title = session.action.title, controls = session.action.controls
        func send(_ control: SessionControl) -> () -> Void { { [center] in center.control(control, session: id) } }

        let row = line(title, symbol: session.action.symbol, run: controls.contains(.reveal) || session.action.onRepeat == .reveal ? send(.reveal) : nil)
        // 没有报告过就是还在预览或等授权，此时没有可以「停止并保留」的内容，只能取消。
        guard let status = session.status else {
            row.subtitle = "尚未开始"
            return [row, line("取消「\(title)」", symbol: "xmark") { [center] in center.cancel(id) }]
        }
        // 收尾可能卡住（如导出），此时「停止」「暂停」都不再起作用，只留取消。
        guard !session.isFinishing else {
            row.subtitle = "正在收尾"
            return [row, line("取消「\(title)」", symbol: "xmark") { [center] in center.cancel(id) }]
        }
        row.subtitle = [status.text, status.fraction.map { $0.formatted(.percent.precision(.fractionLength(0))) }].compactMap(\.self).joined(separator: " · ")
        var entries = [row]
        if status.paused, controls.contains(.resume) { entries.append(line("继续「\(title)」", symbol: "play", run: send(.resume))) }
        if !status.paused, controls.contains(.pause) { entries.append(line("暂停「\(title)」", symbol: "pause", run: send(.pause))) }
        entries.append(controls.contains(.finish) ? line("停止「\(title)」", symbol: "stop.fill", run: send(.finish))
            : line("取消「\(title)」", symbol: "xmark") { [center] in center.cancel(id) })
        return entries
    }
    private func entry(for action: ActionDescriptor) -> NSMenuItem {
        let entry = line(action.title, symbol: action.symbol) { [center] in
            _ = try? center.start(Invocation(action: action.id, source: .menu))   // 失败由 onFailure 统一提示
        }
        // 只当提示显示，不写成 keyEquivalent：否则菜单打开时按下全局键会执行两次。
        if let combo = shortcut(action.id) { entry.badge = NSMenuItemBadge(string: combo.displayText) }
        return entry
    }
    /// - Parameter run: nil 即只读的一行。
    private func line(_ title: String, symbol: String, run: (() -> Void)?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: run == nil ? nil : #selector(choose(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = run
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }
    @objc private func choose(_ sender: NSMenuItem) { (sender.representedObject as? () -> Void)?() }
}
