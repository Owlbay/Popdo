import AppWords
import Contracts
import Look
import SwiftUI

/// 设置里的「功能」总页（规格 7.3）：恢复模式、登记冲突、开关设置损坏时在这里处理。只读清单与开关，不建实例。
struct FeaturesPage: View {
    @Bindable var model: PluginCenterModel
    /// 退出恢复模式即重新启动。
    let restart: () -> Void
    @State private var selection: AnyHashable?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(tr("功能"))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: cardGroupSpacing) {
                        if !ids.isEmpty {
                            KeyboardRows(name: tr("功能"), ids: ids, selection: $selection, act: act) { cursor in
                                VStack(spacing: cardGroupSpacing) {
                                    if model.isRecovering {
                                        WarningBar(tr("恢复模式，功能都没有运行")) { Button(tr("正常启动"), action: restart).buttonStyle(.borderedProminent) }.bar(.recovery, cursor)
                                    }
                                    ForEach(damaged) { item in
                                        WarningBar(item.damaged) {
                                            Button(tr("重置…")) { Task { await model.resetHostPreference(item) } }.accessibilityLabel(tr("重置\(item.title.spacedBefore)…"))
                                        }.bar(.damaged(item.id), cursor)
                                    }
                                    if !model.plugins.isEmpty { CardGroup { ForEach(model.plugins) { plugin($0, cursor) } } }
                                }
                            }
                        }
                        if !model.catalog.conflicts.isEmpty {
                            CardGroup(tr("冲突")) { ForEach(model.catalog.conflicts, id: \.self, content: conflict) }
                        }
                    }
                    .padding(EdgeInsets(top: 4, leading: 24, bottom: 24, trailing: 24))
                }
                .onChange(of: selection) { if let selection { proxy.scrollTo(selection) } }
            }
        }
        .sheet(item: $model.choosing) { plugin in ChooseComponentsView(plugin: plugin) { ids in Task { await model.open(ids) } } }
        .onDisappear { model.choosing = nil }   // 两页共用这个值，留着的话换页后面板会再弹一次
    }

    private func plugin(_ plugin: PluginRow, _ cursor: RowCursor) -> some View {
        let faulty = faulty(plugin), isStopping = plugin.all.contains { $0.state == .stopping }
        return SettingsRow(.component, plugin.title, symbol: plugin.symbol, isDimmed: !plugin.isOn && faulty == nil && !isStopping, minHeight: 42) {
            if isStopping { StoppingLabel() }
            if let faulty { FaultButton(fault: faulty.fault, isDisabled: faulty.row.isBusy) }
            Toggle(tr("开启\(plugin.title.spacedBefore)"), isOn: Binding(get: { plugin.isOn }, set: { _ in Task { await model.togglePlugin(plugin.id) } }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(!plugin.canSwitch)
        } detail: { if let faulty { FaultText(faulty.fault.text) } }
        .row(plugin.id, cursor)
        .id(AnyHashable(plugin.id))
    }
    /// 第一个出毛病的组件。处理完它，下一个接着显示。
    private func faulty(_ plugin: PluginRow) -> (row: ComponentRow, fault: ComponentFault)? {
        plugin.all.lazy.compactMap { row in model.fault(of: row).map { (row, $0) } }.first
    }
    /// 来源加原因；编号给要找出是哪一份的人，放在悬停提示里。
    private func conflict(_ conflict: Catalog.Conflict) -> some View {
        SettingsRow(.component, Words.list(conflict.sources), symbol: "square.on.square", minHeight: 42) { EmptyView() } detail: { FaultText(conflict.reason.brief) }
            .help(conflict.id)
            .accessibilityElement(children: .combine)
    }

    private var damaged: [HostPreference] { model.hostItems.filter { model.damagedHostItems.contains($0.id) } }
    /// 警告条也是一行：它们的按钮不靠系统的「键盘导航」也要到得了。
    private var ids: [AnyHashable] {
        (model.isRecovering ? [AnyHashable(BarID.recovery)] : []) + damaged.map { AnyHashable(BarID.damaged($0.id)) } + model.plugins.map { AnyHashable($0.id) }
    }
    /// 空格开关，回车按那一行的按钮。
    private func act(_ press: KeyPress, _ id: AnyHashable) -> Bool {
        if let bar = id.base as? BarID {
            guard press.key == .return else { return false }
            switch bar {
            case .recovery: restart()
            case .damaged(let id): if let item = damaged.first(where: { $0.id == id }) { Task { await model.resetHostPreference(item) } }
            }
            return true
        }
        guard let plugin = model.plugins.first(where: { AnyHashable($0.id) == id }) else { return false }
        switch press.key {
        case .space where plugin.canSwitch: Task { await model.togglePlugin(plugin.id) }
        case .return:
            guard let faulty = faulty(plugin), !faulty.row.isBusy else { return false }
            faulty.fault.run()
        default: return false
        }
        return true
    }
}
/// 总页顶上的一条警告。
private enum BarID: Hashable { case recovery, damaged(ComponentID) }
extension View {
    /// 警告条自己有不透明的底色，选中时改为描边。
    fileprivate func bar(_ id: BarID, _ cursor: RowCursor) -> some View {
        overlay { if cursor.current == AnyHashable(id) { RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: 2).allowsHitTesting(false) } }
            .row(id, cursor).id(AnyHashable(id))
    }
}
extension Catalog.Conflict.Reason {
    var brief: String {
        switch self {
        case .duplicatePlugin, .duplicateComponent: tr("重复登记，已关闭")
        case .duplicateAction: tr("动作重复登记，已关闭")   // 只关掉重名的动作，所在的组件照常可用
        case .reservedID: tr("编号被占用，已关闭")
        case .incompatibleContract: tr("版本不兼容，已关闭")
        }
    }
}

extension PluginCenterModel {
    /// 总页要不要一直列在侧栏里。不列时仍可从「管理功能…」打开。
    var showsOverview: Bool { isRecovering || !catalog.conflicts.isEmpty || damagedHostItems.contains("host.switches") }
    /// 总页与每个功能一页，交给设置窗口的框架。
    func entries(shortcuts: ShortcutModel, restart: @escaping () -> Void) -> [SidebarEntry] {
        let page = name("功能")
        return [SidebarEntry("features", page.text, symbol: "switch.2", section: .general, isListed: showsOverview, searchNames: SearchNames(page)) { FeaturesPage(model: self, restart: restart) }]
            + plugins.map { plugin in
                SidebarEntry(plugin.id.rawValue, plugin.title, symbol: plugin.symbol, section: .feature, isDimmed: !plugin.isOn,
                             isRunning: plugin.all.contains(where: isActive), needsAttention: plugin.all.contains(where: needsAttention),
                             searchNames: catalog.plugin(plugin.id)?.searchNames ?? SearchNames(),
                             components: sections(of: plugin.id).compactMap(\.find) + plugin.shared.map { findable($0, isListed: false) } + plugin.components.map { findable($0) }) { FeaturePage(model: self, shortcuts: shortcuts, id: plugin.id) }
            }
    }
    /// 页面上有行的动作才能单独命中；其余的（如「钉住」）把别名算在组件上。
    private func findable(_ row: ComponentRow, isListed: Bool = true) -> SidebarEntry.Component {
        let manifest = catalog.component(row.id), actions = manifest?.actions.filter { $0.scope == .global } ?? [], unlisted = actions.filter { !hotkeys.isBindable($0) }
        return .init(title: row.title, aliases: unlisted.flatMap(\.aliases),
                     searchNames: (manifest?.searchNames ?? SearchNames()).adding(aliasesOf: unlisted.map(\.searchNames)), mark: row.id,
                     actions: actions.filter(hotkeys.isBindable).map { .init(title: $0.title, aliases: $0.aliases, searchNames: $0.searchNames, mark: $0.id) }, isListed: isListed)
    }
}
