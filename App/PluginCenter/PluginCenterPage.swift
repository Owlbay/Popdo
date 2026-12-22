import Contracts
import PluginRuntime
import SwiftUI

/// 插件中心：开关、状态与筛选。清单来自描述，打开它不会创建任何业务实例。
struct PluginCenterPage: View {
    @Bindable var model: PluginCenterModel
    /// 退出恢复模式即重新启动。
    let restart: () -> Void
    @FocusState private var isListFocused: Bool
    @FocusState private var isSearching: Bool

    var body: some View {
        NavigationStack(path: $model.path) {
            content
                .safeAreaInset(edge: .top, spacing: 0) { header }
                .navigationTitle("插件中心")
                .navigationDestination(for: ComponentID.self) { ComponentDetailView(model: model, id: $0).id($0) }
        }
        .onChange(of: model.path) { if model.path.isEmpty { isListFocused = true } }   // 从详情回来接着用方向键
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .sheet(item: $model.choosing) { plugin in
            ChooseComponentsView(plugin: plugin) { ids in Task { await model.open(ids) } }
        }
    }

    @ViewBuilder private var content: some View {
        let plugins = model.visiblePlugins, conflicts = model.showsConflicts ? model.catalog.conflicts : []
        if model.catalog.plugins.isEmpty && model.catalog.conflicts.isEmpty {
            ContentUnavailableView("还没有可用的插件", systemImage: "puzzlepiece", description: Text("这个版本只包含菜单栏、命令搜索和设置。"))
                .frame(maxHeight: .infinity)
        } else if plugins.isEmpty && conflicts.isEmpty {
            ContentUnavailableView {
                Label(model.query.isEmpty ? "没有\(model.filter.rawValue)的功能" : "没有找到「\(model.query)」", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text(model.filter == .all ? "可以按插件、组件或命令的名称查找。" : "当前只显示「\(model.filter.rawValue)」。")
            } actions: {
                Button("清除筛选") { model.filter = .all; model.query = "" }
            }.frame(maxHeight: .infinity)
        } else {
            list(plugins, conflicts)
        }
    }

    private func list(_ plugins: [PluginRow], _ conflicts: [Catalog.Conflict]) -> some View {
        List(selection: $model.selection) {
            ForEach(plugins) { plugin in
                PluginRowView(model: model, plugin: plugin).tag(PluginCenterModel.RowID.plugin(plugin.id))
                if !plugin.isSingle {
                    ForEach(plugin.components) { row in
                        ComponentRowView(model: model, row: row, isPluginOn: plugin.isOn).tag(PluginCenterModel.RowID.component(row.id))
                    }
                }
            }
            if !conflicts.isEmpty {
                Section("已隔离") { ForEach(conflicts, id: \.self) { ConflictRow(conflict: $0) } }
            }
        }
        .listStyle(.inset)
        .focused($isListFocused)
        .accessibilityLabel("插件与组件")
        // 不依赖系统的「键盘导航」设置：方向键选中，空格开关，回车看详情。
        .onKeyPress(.space) { toggleSelection() }
        .onKeyPress(.return) { openSelection() }
        .contextMenu(forSelectionType: PluginCenterModel.RowID.self) { ids in
            if let id = ids.first.flatMap(component) { Button("查看详情") { model.path = [id] } }
        } primaryAction: { ids in
            if let id = ids.first.flatMap(component) { model.path = [id] }
        }
    }
    /// 单组件插件的那一行就是它唯一的组件。
    private func component(_ row: PluginCenterModel.RowID) -> ComponentID? {
        switch row {
        case .component(let id): id
        case .plugin(let id): model.plugins.first { $0.id == id && $0.isSingle }?.components.first?.id
        }
    }
    private func openSelection() -> KeyPress.Result {
        guard let id = model.selection.flatMap(component) else { return .ignored }
        model.path = [id]
        return .handled
    }
    private func toggleSelection() -> KeyPress.Result {
        switch model.selection {
        case .plugin(let id):
            guard let plugin = model.plugins.first(where: { $0.id == id }), plugin.canSwitch else { return .ignored }
            Task { await model.setPlugin(id, on: !plugin.isOn) }
        case .component(let id):
            guard let row = model.row(id), row.canSwitch, model.plugin(of: id)?.isOn == true else { return .ignored }
            Task { await model.setComponent(id, on: !row.isOn) }
        case nil: return .ignored
        }
        return .handled
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.isRecovering {
                Notice(symbol: "cross.case", title: "恢复模式：全部功能已暂停",
                       text: "这次启动时按住了 Shift。可以先停用有问题的功能，再正常启动。") { Button("正常启动", action: restart) }
            }
            ForEach(model.hostItems.filter { model.damagedHostItems.contains($0.id) }) { item in
                Notice(symbol: "exclamationmark.triangle", title: "\(item.title)无法读取", text: "已暂用默认值，并保留原来的数据。") {
                    Button("仅重置该项…") { Task { await model.resetHostPreference(item) } }
                }
            }
            HStack(spacing: 12) {
                Picker("筛选", selection: $model.filter) { ForEach(PluginCenterModel.Filter.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(minLength: 0)
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("搜索", text: $model.query, prompt: Text("名称或命令")).accessibilityLabel("查找插件或命令")
                        .textFieldStyle(.plain).labelsHidden().focused($isSearching)
                        .onExitCommand { model.query = ""; isListFocused = true }
                        .onSubmit { isListFocused = true }
                        .onKeyPress(.downArrow) { isListFocused = true; return .handled }
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 6))
                .frame(maxWidth: 220)
            }
            // 与系统各应用一致的查找键。
            .background { Button("查找") { isSearching = true }.keyboardShortcut("f").hidden() }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// 页首的一条说明，带一个处理入口。
private struct Notice<Actions: View>: View {
    let symbol: String, title: String, text: String
    @ViewBuilder let actions: Actions
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.orange).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(2)   // 不能固定高度：会按最窄宽度折行，把窗口撑高
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            actions
        }
        .padding(10)
        .background(.orange.opacity(0.12), in: .rect(cornerRadius: 8))
    }
}

private struct PluginRowView: View {
    let model: PluginCenterModel, plugin: PluginRow
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: plugin.symbol).font(.title3).frame(width: 26).foregroundStyle(plugin.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(plugin.title).fontWeight(.semibold)
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if plugin.isSingle, let row = plugin.components.first { ComponentControls(model: model, row: row) }
            Toggle(plugin.isSingle ? "启用「\(plugin.title)」" : "启用整个「\(plugin.title)」插件", isOn: Binding(get: { plugin.isOn }, set: { on in Task { await model.setPlugin(plugin.id, on: on) } }))
                .labelsHidden().toggleStyle(.switch).disabled(!plugin.canSwitch)
            if plugin.isSingle, let row = plugin.components.first { DetailButton(model: model, row: row) } else { DetailButton.space }
        }.padding(.vertical, 6)
    }
    private var detail: String? {
        if plugin.isSingle { return plugin.components.first.map(\.summary).flatMap { $0.isEmpty ? nil : $0 } }
        if plugin.isOn { return nil }
        return plugin.reopening.isEmpty ? "已关闭，打开时选择要用的功能" : "已关闭，打开后启用：\(plugin.reopening.joined(separator: "、"))"
    }
}
private struct ComponentRowView: View {
    let model: PluginCenterModel, row: ComponentRow, isPluginOn: Bool
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                if !row.summary.isEmpty { Text(row.summary).font(.callout).foregroundStyle(.secondary) }
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            ComponentControls(model: model, row: row)
            Toggle("启用「\(row.title)」", isOn: Binding(get: { row.isOn }, set: { on in Task { await model.setComponent(row.id, on: on) } }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                // 总开关关着时不能逐个拨；要只开这一个，到详情里开。
                .disabled(!row.canSwitch || !isPluginOn)
            DetailButton(model: model, row: row)
        }.padding(.leading, 52).padding(.vertical, 3)
    }
}
/// 状态文字，以及释放失败时的重试。
private struct ComponentControls: View {
    let model: PluginCenterModel, row: ComponentRow
    var body: some View {
        if case .releaseFailed = row.state {
            Button("重新释放") { Task { await model.retryRelease(row.id) } }.controlSize(.small).disabled(row.isBusy)
        }
        StatusLabel(row: row)
    }
}
struct StatusLabel: View {
    let row: ComponentRow
    var body: some View {
        HStack(spacing: 4) {
            if row.state == .stopping || row.isBusy { ProgressView().controlSize(.mini).accessibilityHidden(true) }
            if row.issues.contains(where: \.isFault) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("需要处理")
            }
            Text(row.statusText).foregroundStyle(.secondary)
        }.font(.callout).accessibilityElement(children: .combine)
    }
}
private struct DetailButton: View {
    let model: PluginCenterModel, row: ComponentRow
    static var space: some View { Color.clear.frame(width: 18, height: 1).accessibilityHidden(true) }
    var body: some View {
        Button { model.path = [row.id] } label: { Image(systemName: "info.circle").font(.title3).frame(width: 18) }
            .buttonStyle(.borderless).help("「\(row.title)」的详情").accessibilityLabel("「\(row.title)」的详情")
    }
}

private struct ConflictRow: View {
    let conflict: Catalog.Conflict
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(conflict.reason.explanation)
                Text("\(conflict.id) · 来自 \(conflict.sources.joined(separator: "、"))").font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
        } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("需要处理") }
        .padding(.vertical, 3)
    }
}
extension Catalog.Conflict.Reason {
    var explanation: String {
        switch self {
        case .duplicatePlugin: "插件编号重复，同名双方都已停用"
        case .duplicateComponent: "组件编号重复，同名双方都已停用"
        case .duplicateAction: "命令编号重复，同名命令都已停用，其他命令不受影响"
        case .reservedID: "占用了 MacToolkit 自己的编号，插件一方已停用"
        case .incompatibleContract: "插件版本与当前 MacToolkit 不兼容"
        }
    }
}

/// 首次打开、默认又都关着的插件，由用户决定开哪几个（PLG-06）。
struct ChooseComponentsView: View {
    let plugin: PluginRow
    let open: (Set<ComponentID>) -> Void
    @State private var chosen: Set<ComponentID> = []
    @State private var selection: ComponentID?
    @FocusState private var isListFocused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("打开「\(plugin.title)」的哪些功能？").font(.headline)
            Text("这些功能默认都关闭，以后随时可以在插件中心改。").font(.callout).foregroundStyle(.secondary)
            List(plugin.components, selection: $selection) { row in
                Toggle(isOn: Binding(get: { chosen.contains(row.id) }, set: { _ in toggle(row.id) })) {
                    Text(row.title)
                    if !row.summary.isEmpty { Text(row.summary) }
                }.padding(.vertical, 3)
            }
            .listStyle(.bordered).frame(minHeight: 120)
            .focused($isListFocused)
            .accessibilityLabel("可选功能")
            .onKeyPress(.space) { selection.map(toggle); return selection == nil ? .ignored : .handled }
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("打开") { open(chosen); dismiss() }.keyboardShortcut(.defaultAction).disabled(chosen.isEmpty)
            }
        }
        .padding(20).frame(width: 420)
        .onAppear { selection = plugin.components.first?.id; isListFocused = true }
    }
    private func toggle(_ id: ComponentID) { if chosen.remove(id) == nil { chosen.insert(id) } }
}
