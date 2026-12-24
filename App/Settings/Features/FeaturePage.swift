import Contracts
import Look
import SwiftUI

/// 设置里一个功能的页（规格 7.2）：总开关、各组件的开关与状态、动作的快捷键。
/// 两个模型只读，不在这里启停：换页时侧栏还要靠它们更新。
struct FeaturePage: View {
    @Bindable var model: PluginCenterModel
    let shortcuts: ShortcutModel, id: PluginID
    /// 键盘停着的行：`ComponentID`、`ActionID`（与 `searchMark(_:)` 用的值相同）或 `FailureID`。
    @State private var selection: AnyHashable?
    @State private var menuPlace = MenuAnchor.Place()
    @State private var sections = FeatureSections()
    /// 从别处定位来的组件，标法与查找命中的相同。
    @State private var revealed: AnyHashable?
    /// 来过几次，同一处再来一次也要再滚过去。
    @State private var arrivals = 0
    @Environment(\.searchMark) private var mark

    var body: some View {
        VStack(spacing: 0) {
            if let plugin = model.plugins.first(where: { $0.id == id }) {
                header(plugin)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: cardGroupSpacing) {
                            ForEach(Permission.allCases.filter { permission in plugin.all.contains { model.deniedPermissions(of: $0).contains(permission) } }, id: \.self) { permission in
                                WarningBar("\(plugin.title)需要「\(permission.title)」权限") { allow(permission) }
                            }
                            KeyboardRows(name: plugin.title, ids: ids(plugin), selection: $selection, act: act) { cursor in
                                VStack(spacing: cardGroupSpacing) {
                                    ForEach(plugin.shared.filter(hasCard)) { shared($0, cursor) }
                                    if plugin.isSingle, let row = plugin.components.first { single(row, cursor) } else {
                                        CardGroup { ForEach(plugin.components) { block($0, cursor) } }
                                    }
                                }
                            }
                            ForEach(sections.pages) { $0.view }
                        }
                        .padding(EdgeInsets(top: 4, leading: 24, bottom: 24, trailing: 24))
                    }
                    // 点着键帽录入时不滚：设置区里也有键帽，滚回上面的动作行，正点着的那个就出了屏幕。
                    .onChange(of: selection) { if let selection, selection != shortcuts.recording.map(AnyHashable.init) { proxy.scrollTo(selection) } }
                    // 刚换到这一页时设置区下一轮才摆好，所以不在取到目标的那一刻滚。
                    .task(id: arrivals) {
                        if let anchor = sections.anchor { proxy.scrollTo(anchor, anchor: .center) } else if let revealed { proxy.scrollTo(revealed) }
                    }
                }
            }
        }
        .background { KeyCapture(recorder: shortcuts.recorder) }
        .onChange(of: shortcuts.recording) { if let id = shortcuts.recording { selection = id } }
        // 换到别的行就不再录入，没录成的红框也收起。
        .onChange(of: selection) {
            if let id = shortcuts.recording ?? shortcuts.recorder.failure?.id, selection != AnyHashable(id) { shortcuts.recorder.cancel() }
        }
        .sheet(item: $model.choosing) { plugin in ChooseComponentsView(plugin: plugin) { ids in Task { await model.open(ids) } } }
        .environment(\.searchMark, revealed ?? mark).environment(\.revealAnchor, sections.anchor)
        .onAppear { sections.open(model.sections(of: id), context: model.wiring.context); land() }
        .onChange(of: model.landing) { land() }
        .onChange(of: mark) { if mark != nil { revealed = nil; sections.anchor = nil } }   // 查找又命中了别处，只标新的那一处
        .onDisappear {
            sections.close()
            model.choosing = nil   // 两页共用这个值，留着的话换页后面板会再弹一次
        }
    }
    /// 停到要去的那一处。页面已经开着时只送新参数，不重建设置区。
    private func land() {
        guard let landing = model.takeLanding(on: id.rawValue) else { return }
        revealed = landing.component.map(AnyHashable.init)
        if let revealed { selection = revealed }
        sections.anchor = landing.anchor
        if let argument = landing.argument { sections.deliver(argument) }
        arrivals += 1
    }

    // MARK: 页头

    @ViewBuilder private func header(_ plugin: PluginRow) -> some View {
        // 公共部分没有组件行，该在行上说的、点的都放到页头。
        let faults = plugin.shared.compactMap { row in model.fault(of: row).map { (row: row, fault: $0) } }
        let resets = plugin.all.compactMap { row in reset(row, title: plugin.isSingle && !plugin.shared.contains(row) ? "重置设置…" : "重置「\(row.title)」的设置…") }
        let erases = plugin.shared.compactMap { erase($0, title: "清除「\($0.title)」的数据…") }
        PageHeader(plugin.title) {
            ForEach(faults, id: \.row.id) { row, fault in
                FaultText(fault.text)
                FaultButton(fault: fault, isDisabled: row.isBusy)
            }
            if !(resets + erases).isEmpty { MoreButton(sections: [resets, erases].filter { !$0.isEmpty }) }
            HeaderSwitch(name: "开启\(plugin.title)", isOn: plugin.isOn, isEnabled: plugin.canSwitch) { on in Task { await model.setPlugin(id, on: on) } }
                .fixedSize()
        }
        .contentShape(.rect)
        // 只有一个组件时没有单独的组件行，它的右键菜单放在这里。
        .contextMenu { if plugin.isSingle, let row = plugin.components.first { KeyCommandList(sections: menu(row)) } }
    }

    // MARK: 组件

    /// 组件行连同它的动作行。
    private func block(_ row: ComponentRow, _ cursor: RowCursor) -> some View {
        VStack(spacing: 0) {
            componentRow(row, hasSwitch: true, cursor)
            notes(row, cursor)
            // 设置区可能什么都没显示，那时不留白。
            Followed {
                VStack(spacing: 0) {
                    ForEach(sections.below(row.id)) { $0.view }
                    ForEach(actions(of: row.id)) { action($0, of: row, kind: .action, cursor) }
                }
                Color.clear.frame(height: 6)
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel(row.title)
        .searchMark(row.id)
    }
    /// 只有一个组件的功能：开关在页头，动作各占一格；有状态要说、或行尾有设置时才有组件行。
    private func single(_ row: ComponentRow, _ cursor: RowCursor) -> some View {
        CardGroup {
            if hasRow(row) { componentRow(row, hasSwitch: false, cursor) }
            cells(row, sections.below(row.id), cursor)
        }.searchMark(row.id)
    }
    /// 公共部分：没有组件行也没有开关，排在组件卡之前（画板 LangSetTrans）。行尾的设置没有行可放，与下方的放在一起。
    private func shared(_ row: ComponentRow, _ cursor: RowCursor) -> some View {
        CardGroup { cells(row, sections.below(row.id) + sections.trailing(row.id), cursor) }.accessibilityElement(children: .contain).accessibilityLabel(row.title)
    }
    private func hasCard(_ shared: ComponentRow) -> Bool {
        hasNotes(shared) || !actions(of: shared.id).isEmpty || !(sections.below(shared.id) + sections.trailing(shared.id)).isEmpty
    }
    @ViewBuilder private func cells(_ row: ComponentRow, _ sections: [FeatureSections.Item], _ cursor: RowCursor) -> some View {
        let actions = actions(of: row.id)
        if hasNotes(row) { VStack(spacing: 0) { notes(row, cursor) } }
        if !sections.isEmpty {
            // 与第一个动作合成一格，线自己画：设置区可能什么都没显示，交给 `CardGroup` 会多出一条线。
            VStack(spacing: 0) {
                Followed {
                    VStack(spacing: 0) { ForEach(sections) { $0.view } }
                    if actions.isEmpty { Color.clear.frame(height: 0) } else { Divider().padding(.horizontal, 14) }
                }
                actions.first.map { action($0, of: row, kind: .item, cursor) }
            }
        }
        ForEach(sections.isEmpty ? actions : Array(actions.dropFirst())) { action($0, of: row, kind: .item, cursor) }
    }

    private func componentRow(_ row: ComponentRow, hasSwitch: Bool, _ cursor: RowCursor) -> some View {
        let fault = model.fault(of: row)
        var isUnreleased: Bool { if case .releaseFailed = row.state { true } else { false } }
        return SettingsRow(.component, row.title, symbol: model.symbol(of: row.id), isDimmed: row.state == .off) {
            if row.state == .stopping { StoppingLabel() }
            ForEach(model.deniedPermissions(of: row), id: \.self) { permission in
                Image(systemName: "exclamationmark.triangle").font(.system(size: 13)).foregroundStyle(.warning).accessibilityLabel("缺\(permission.title)权限")
                allow(permission)
            }
            if let fault { FaultButton(fault: fault, isDisabled: row.isBusy) }
            ForEach(sections.trailing(row.id)) { $0.view }
            // 没停干净时开关拨不动，画板上也不画。
            if hasSwitch, !isUnreleased {
                Toggle("开启\(row.title)", isOn: Binding(get: { row.isOn }, set: { on in Task { await model.setComponent(row.id, on: on) } }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(!row.canSwitch)
            }
        } detail: { if let fault { FaultText(fault.text) } }
        .background { if selection == AnyHashable(row.id) { MenuAnchor(place: menuPlace) } }
        .row(row.id, cursor)
        .contextMenu { KeyCommandList(sections: menu(row)) }
    }
    private func hasStatus(_ row: ComponentRow) -> Bool {
        row.state == .stopping || model.fault(of: row) != nil || !model.deniedPermissions(of: row).isEmpty
    }

    private func hasRow(_ row: ComponentRow) -> Bool { hasStatus(row) || !sections.trailing(row.id).isEmpty }

    /// 组件行下面的小字：最近一次没完成、可选搭配。
    @ViewBuilder private func notes(_ row: ComponentRow, _ cursor: RowCursor) -> some View {
        if let reason = model.failureReason(of: row.id) {
            HStack(spacing: 10) {
                Text(reason).font(.system(size: 12)).foregroundStyle(.failure).help(model.lastFailure(of: row.id).map { "「\($0.action)」没有完成" } ?? "")
                Spacer(minLength: 0)
                Button { model.clearFailure(of: row.id) } label: { Text("知道了").font(.system(size: 12)) }
            }.padding(EdgeInsets(top: 4, leading: 41, bottom: 4, trailing: 14)).frame(minHeight: 34)
                .row(FailureID(component: row.id), cursor).id(AnyHashable(FailureID(component: row.id)))
        }
        ForEach(optionalPartners(of: row.id), id: \.title) { partner in
            // 恢复模式下全都用不了，不等于用户关掉了它。
            Text("可搭配「\(partner.title)」\(partner.isOn || model.isRecovering ? "" : "，未开启")").font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading).padding(EdgeInsets(top: 0, leading: 41, bottom: 0, trailing: 14))
        }
    }
    private func hasNotes(_ row: ComponentRow) -> Bool { model.failureReason(of: row.id) != nil || !optionalPartners(of: row.id).isEmpty }
    private func optionalPartners(of id: ComponentID) -> [(title: String, isRequired: Bool, isOn: Bool)] {
        model.catalog.component(id).map(model.partners)?.filter { !$0.isRequired } ?? []
    }
    private func allow(_ permission: Permission) -> some View {
        Button("去允许") { model.openSettings(permission) }.buttonStyle(.borderedProminent).controlSize(.large).accessibilityLabel("去允许「\(permission.title)」")
    }

    // MARK: 动作

    /// 全部可绑定的动作；只在选区工具栏里出现的画具不能绑键，因此不在其中。
    private func actions(of id: ComponentID) -> [ShortcutRow] { model.catalog.component(id)?.actions.compactMap { shortcuts.row($0.id) } ?? [] }
    private func action(_ action: ShortcutRow, of row: ComponentRow, kind: SettingsRowKind, _ cursor: RowCursor) -> some View {
        SettingsRow(kind, action.title, minHeight: kind == .item ? 38 : nil) {
            // 组件自己关着时开关就在上面，不再说一遍；这里只说缺了别的功能。
            if case .paused(let reason?, let provider) = action.status, provider != row.id {
                Text(reason).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                if let provider {
                    Button { Task { await model.setComponent(provider, on: true) } } label: { Text("去开启").font(.system(size: 12)) }.accessibilityLabel("\(reason)，去开启")
                }
            }
            ShortcutKeyField(model: shortcuts, row: action)
        }
        .row(action.id, cursor)
        .accessibilityElement(children: .contain).accessibilityLabel(action.title)
        .searchMark(action.id)
    }

    // MARK: 菜单

    private func menu(_ row: ComponentRow) -> [[KeyCommand]] {
        let commands = [reset(row, title: "重置设置…"), erase(row, title: "清除数据…")].compactMap(\.self)
        return commands.isEmpty ? [] : [commands]
    }
    /// 没有存数据的组件返回 nil。
    private func erase(_ row: ComponentRow, title: String) -> KeyCommand? {
        guard model.catalog.component(row.id)?.erasable.isEmpty == false else { return nil }
        return KeyCommand(title: title, symbol: "trash", isEnabled: isSettled(row)) { [model] in Task { await model.eraseData(row.id) } }
    }
    /// 没有设置可存的组件返回 nil。
    private func reset(_ row: ComponentRow, title: String) -> KeyCommand? {
        guard model.catalog.component(row.id)?.declaredCapabilities.contains(Capability.preferences.id) == true else { return nil }
        return KeyCommand(title: title, symbol: "arrow.counterclockwise", isEnabled: isSettled(row)) { [model] in Task { await model.resetPreferences(row.id) } }
    }
    private func isSettled(_ row: ComponentRow) -> Bool { !row.isBusy && row.state != .stopping }

    // MARK: 键盘

    private func ids(_ plugin: PluginRow) -> [AnyHashable] {
        plugin.all.flatMap { row in
            (plugin.shared.contains(row) || plugin.isSingle && !hasRow(row) ? [] : [AnyHashable(row.id)]) + (model.failureReason(of: row.id) == nil ? [] : [AnyHashable(FailureID(component: row.id))])
                + actions(of: row.id).map { AnyHashable($0.id) }
        }
    }
    /// 动作行：回车录入，⌫ 清除，与快捷键页相同。「最近一次没完成」：回车即「知道了」。组件行：空格开关，回车按那一行的按钮，⌃⏎（系统的「显示菜单」）打开右键菜单。
    private func act(_ press: KeyPress, _ id: AnyHashable) -> Bool {
        if let action = id.base as? ActionID {
            switch press.key {
            case .return: shortcuts.begin(action)
            case "\u{7F}", .delete, .deleteForward: shortcuts.clear(action)   // ⌫ 实际送来的是 U+007F
            default: return false
            }
            return true
        }
        if let failure = id.base as? FailureID {
            guard press.key == .return, let plugin = model.plugins.first(where: { $0.id == self.id }) else { return false }
            let index = ids(plugin).firstIndex(of: id)
            model.clearFailure(of: failure.component)
            // 停到补上来的那一行，不用从头走。
            let left = ids(plugin)
            selection = index.flatMap { left.isEmpty ? nil : left[min($0, left.count - 1)] }
            return true
        }
        guard let component = id.base as? ComponentID, let row = model.row(component) else { return false }
        switch press.key {
        case .space where row.canSwitch: Task { await model.setComponent(component, on: !row.isOn) }
        case .return where press.modifiers.contains(.control):
            let menu = menu(row)
            guard !menu.isEmpty, let view = menuPlace.view else { return false }
            NSMenu(menu, title: row.title).popUp(positioning: nil, at: NSPoint(x: 41, y: view.isFlipped ? view.bounds.maxY : 0), in: view)
        case .return:
            if let fault = model.fault(of: row) { if !row.isBusy { fault.run() } } else if let permission = model.deniedPermissions(of: row).first { model.openSettings(permission) }
            else { return false }
        default: return false
        }
        return true
    }
}
/// 「最近一次没完成」那条小行。
private struct FailureID: Hashable { let component: ComponentID }
