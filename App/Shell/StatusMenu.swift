import AppKit
import Contracts
import Look
import PluginRuntime

/// 菜单栏图标，菜单的内容见 `MenuContent`。图标跟着运行时的变化走，打开菜单时也重算一次。
@MainActor final class StatusMenu: MenuContent {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var changes: [Subscription] = []
    /// 图标现在是不是「需要处理」；nil 即还没设过。
    private var isAlerting: Bool?

    /// - Parameters:
    ///   - runtime: 与 `vault` 一起决定图标要不要提醒；不给就一直是待命。
    ///   - permissionChanges: 授权可能变了的时候发，不经过运行时。
    init(center: any CommandCenter, shortcut: @escaping (ActionID) -> KeyCombo?, runtime: PluginRuntime? = nil, vault: PreferenceVault? = nil,
         permissions: (any PermissionAccess)? = nil, permissionChanges: ChangeSignal? = nil,
         front: @escaping () -> ScreenTarget? = { nil }, restart: @escaping () -> Void = {}) {
        super.init(center: center, shortcut: shortcut, runtime: runtime, vault: vault, permissions: permissions, front: front, restart: restart)
        item.button?.toolTip = "一下"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        refreshIcon()
        changes = [runtime?.changes, permissionChanges].compactMap { $0?.observe { [weak self] in self?.refreshIcon() } }
    }
    /// 用户在系统设置里改授权时本应用在后台，收不到信号；打开菜单时补上，图标与眼前的状态不会相反。
    override func menuNeedsUpdate(_ menu: NSMenu) { super.menuNeedsUpdate(menu); refreshIcon() }
    func remove() { NSStatusBar.system.removeStatusItem(item) }

    /// 重算图标状态。重置读不出来的设置不发 `runtime.changes`，做完要自己调它。
    func refreshIcon() {
        let needsAttention = needsAttention
        guard isAlerting != needsAttention else { return }
        isAlerting = needsAttention
        item.button?.image = needsAttention ? BrandMark.attention(size: 18, bar: Self.bar, triangle: Self.triangle) : BrandMark.template(size: 18)
        item.button?.setAccessibilityLabel(needsAttention ? "「一下」菜单，需要处理" : "「一下」菜单")
    }
    // 不是模板图，系统不会替它换色。菜单栏的深浅随桌面图片变，与应用外观无关，所以画的时候才取。
    private static let bar = color(light: .black, dark: .white)
    private static let triangle = color(light: NSColor(srgbRed: 0xC4 / 255, green: 0x6A / 255, blue: 0, alpha: 1),
                                        dark: NSColor(srgbRed: 0xF2 / 255, green: 0xB0 / 255, blue: 0x4A / 255, alpha: 1))
    private static func color(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }
}

/// 菜单的内容。每次打开时重新读取会话与可用动作，不缓存状态。与图标分开，测试不必往菜单栏放图标。
@MainActor class MenuContent: NSObject, NSMenuDelegate {
    private let center: any CommandCenter
    /// 动作当前绑定的全局键，只用于显示。
    private let shortcut: (ActionID) -> KeyCombo?
    private let runtime: PluginRuntime?, vault: PreferenceVault?, permissions: (any PermissionAccess)?
    private let front: () -> ScreenTarget?, restart: () -> Void
    /// 这次打开时的前台窗口与后台活动。
    private var target: ScreenTarget?, activities: [(component: ComponentID, activity: Activity)] = []

    /// 首层的常用项，次序固定。没交付或此刻不可用的不列。
    private static let common: [ActionID] = ["host.search", "capture.shot.region", "ocr.text.region", "translate.text"]
    /// 同一组件能进菜单的动作比这多就收进它自己的子菜单。
    private static let inlineLimit = 8
    /// 只看清单，不看此刻可用与否：否则换个前台应用，窗口布局的子菜单就会散开平铺。
    private static func isListable(_ action: ActionDescriptor) -> Bool {
        if case .control = action.role { return false }
        return action.scope == .global && action.entries.contains(.menu) && action.accepts.contains(.empty)
    }

    /// - Parameter front: 菜单打开时取一次前台窗口，交给 `usesTarget` 的动作。
    /// - Parameter restart: 恢复模式里的「正常启动」。
    init(center: any CommandCenter, shortcut: @escaping (ActionID) -> KeyCombo?, runtime: PluginRuntime? = nil, vault: PreferenceVault? = nil,
         permissions: (any PermissionAccess)? = nil, front: @escaping () -> ScreenTarget? = { nil }, restart: @escaping () -> Void = {}) {
        self.center = center; self.shortcut = shortcut; self.runtime = runtime; self.vault = vault; self.permissions = permissions; self.front = front; self.restart = restart
    }

    /// 有没有事要用户处理。权限与侧栏同一个算法；不缓存，每次现查。
    var needsAttention: Bool {
        guard let runtime, let vault else { return false }
        return runtime.recovering
            || (["host.switches", "host.hotkeys"] as [ComponentID]).contains { vault.damaged.contains($0) || vault.hasBackup($0) }
            || runtime.catalog.components.contains { component in
                if case .releaseFailed = runtime.state(of: component.id) { return true }
                guard let permissions else { return false }
                return !component.deniedPermissions(isOn: runtime.isOn(component.id), wasAsked: permissions.wasAsked, isGranted: permissions.isGranted).isEmpty
            }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        target = front(); activities = center.activities
        let actions = center.actions(for: .empty, target: nil, from: .menu)
        func entries(_ ids: [ActionID]) -> [NSMenuItem] { ids.compactMap { id in actions.first { $0.id == id } }.map(entry(for:)) }
        let end = entries(["host.settings", "host.quit"])
        guard runtime?.recovering != true else {
            return fill(menu, [[line("恢复模式", symbol: "exclamationmark.triangle", run: nil)], [line("正常启动", symbol: "arrow.clockwise", run: restart)] + end])
        }
        let sessions = center.sessions.filter { !$0.action.controls.isEmpty }
        // 组件正在停止时仍会报告它保持的状态，但那时动作已经点不了。
        let holdings = center.holdings.filter { center.availability(of: $0.action, kind: .empty, from: .menu) == nil }
        // 带状态文字的各成一段，一行只读的状态加它的动作；其余的点那一行就执行，合成一段。
        let active = sessions.map(entries(for:)) + holdings.filter { $0.detail != nil }.map { [row(for: $0)] + entries([$0.action] + $0.more) }
            + [holdings.filter { $0.detail == nil }.flatMap { [row(for: $0)] + entries($0.more) }]

        // 已经是活动行的不再列一遍，任务的控制也都在它自己那几行里。
        let shown = Set(["host.settings", "host.quit"] + holdings.flatMap { [$0.action] + $0.more } + sessions.map(\.action.id))
        let listed = actions.filter { if case .control = $0.role { false } else { !shown.contains($0.id) } }
        guard listed.contains(where: { center.catalog.owner(of: $0.id) != .host }) else {
            return fill(menu, active + [entries(["host.search", "host.plugins"]), end])
        }
        let tools = line("全部工具", symbol: "ellipsis", run: nil), list = NSMenu()
        fill(list, ToolSection.split(listed, in: center.catalog).map(rows(for:)))
        tools.submenu = list
        fill(menu, active + [entries(Self.common), [tools] + end])
    }
    /// 一段里的各行。同一组件的动作已经排在一起，清单里写得太多的收成一行子菜单，按动作写的 `section` 分段。
    private func rows(for actions: [ActionDescriptor]) -> [NSMenuItem] {
        let catalog = center.catalog, owners = actions.map { catalog.owner(of: $0.id) }
        return owners.indices.filter { $0 == 0 || owners[$0] != owners[$0 - 1] }.flatMap { first -> [NSMenuItem] in
            let own = actions[first...].prefix { catalog.owner(of: $0.id) == owners[first] }
            guard let component = owners[first].flatMap(catalog.component), component.actions.count(where: Self.isListable) > Self.inlineLimit else { return own.map(entry(for:)) }
            let symbol = component.symbol.isEmpty ? catalog.plugin(of: component.id).flatMap(catalog.plugin)?.symbol ?? "" : component.symbol
            let row = line(component.title, symbol: symbol, run: nil), list = NSMenu()
            fill(list, Dictionary(grouping: own, by: \.placement.section).sorted { $0.key < $1.key }.map { $0.value.map(entry(for:)) })
            row.submenu = list
            return [row]
        }
    }
    /// 段与段之间一条分隔线，空段不留。
    private func fill(_ menu: NSMenu, _ sections: [[NSMenuItem]]) {
        menu.removeAllItems()
        for section in sections where !section.isEmpty {
            if menu.numberOfItems > 0 { menu.addItem(.separator()) }
            section.forEach(menu.addItem)
        }
    }
    /// 进行中的任务：一行状态，下面是它支持的控制。每一项都认准会话编号，菜单开着时会话换了也不会停错。
    private func entries(for session: Session) -> [NSMenuItem] {
        let id = session.id, title = session.action.title, controls = session.action.controls
        func send(_ control: SessionControl) -> () -> Void { { [center] in center.control(control, session: id) } }
        func row(_ status: String) -> NSMenuItem {
            line("\(title) \(status)", symbol: session.action.symbol, run: controls.contains(.reveal) || session.action.onRepeat == .reveal ? send(.reveal) : nil)
        }
        let cancel = line("取消\(title)", symbol: "xmark") { [center] in center.cancel(id) }

        // 没有报告过就是还在预览或等授权，此时没有可以「停止并保留」的内容，只能取消。
        guard let status = session.status else { return [row("尚未开始"), cancel] }
        // 收尾可能卡住（如导出），此时「停止」「暂停」都不再起作用，只留取消。
        guard !session.isFinishing else { return [row("正在收尾"), cancel] }
        var entries = [row([status.text, status.fraction.map { $0.formatted(.percent.precision(.fractionLength(0))) }].compactMap(\.self).joined(separator: " · "))]
        if status.paused, controls.contains(.resume) { entries.append(line("继续\(title)", symbol: "play.fill", run: send(.resume))) }
        if !status.paused, controls.contains(.pause) { entries.append(line("暂停\(title)", symbol: "pause.fill", run: send(.pause))) }
        entries.append(controls.contains(.finish) ? line("停止\(title)", symbol: "stop.fill", run: send(.finish)) : cancel)
        return entries
    }
    private func row(for holding: Holding) -> NSMenuItem {
        let row = holding.detail.map { line("\(holding.title) \($0)", symbol: holding.symbol, run: nil) }
            ?? line(holding.title, symbol: holding.symbol, run: start(holding.action))
        if holding.count > 0 { row.badge = NSMenuItemBadge(count: holding.count) }
        return row
    }
    private func entry(for action: ActionDescriptor) -> NSMenuItem {
        let entry = line(action.title, symbol: action.symbol, run: start(action.id))
        let own = activities.filter { $0.activity.control == action.id && $0.component == center.catalog.owner(of: action.id) }.map(\.activity)
        // 「暂停」「取消」也是某条活动的控制，打勾会被读成「已暂停」，所以只认声明了是开关的。
        if action.isToggle, !own.isEmpty { entry.state = .on }
        // 行尾只有一处：停着的时候先说为什么停着，快捷键让位。
        if let reason = own.lazy.compactMap({ if case .deferred(let reason) = $0.state { reason } else { nil } }).first {
            entry.badge = NSMenuItemBadge(string: reason.text)
        // 只当提示显示，不写成 keyEquivalent：否则菜单打开时按下全局键会执行两次。
        } else if let combo = shortcut(action.id) { entry.badge = NSMenuItemBadge(string: combo.displayText) }
        return entry
    }
    private func start(_ action: ActionID) -> () -> Void {
        let target = center.catalog.action(action)?.usesTarget == true ? target : nil
        return { [center] in _ = try? center.start(Invocation(action: action, source: .menu, target: target)) }   // 失败由 onFailure 统一提示
    }
    /// - Parameter run: nil 即只读的一行。
    private func line(_ title: String, symbol: String, run: (() -> Void)?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: run == nil ? nil : #selector(choose(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = run
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        if #available(macOS 27, *) { item.preferredImageVisibility = .visible }   // 不写的话系统默认藏起菜单图标
        return item
    }
    @objc private func choose(_ sender: NSMenuItem) { (sender.representedObject as? () -> Void)?() }
}
