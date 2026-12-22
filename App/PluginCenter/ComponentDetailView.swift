import Contracts
import PluginRuntime
import SwiftUI

/// 一个组件的全部信息与处理入口（PLG-01）。占用与空间只在这一页开着时读。
struct ComponentDetailView: View {
    let model: PluginCenterModel, id: ComponentID

    var body: some View {
        if let component = model.catalog.component(id), let row = model.row(id) {
            Form {
                overview(component, row)
                issues(row)
                actions(component, row)
                partners(component)
                permissions(component)
                usage(component, row)
                data(component, row)
                lastFailure
            }
            .formStyle(.grouped)
            .safeAreaInset(edge: .top, spacing: 0) { back }
            .navigationTitle(component.title)
            .navigationBarBackButtonHidden()
        }
    }

    /// 设置窗口没有工具栏，系统的返回按钮无处可放。
    private var back: some View {
        HStack {
            Button { model.path = [] } label: { Label("插件中心", systemImage: "chevron.left") }
                .buttonStyle(.borderless).keyboardShortcut(.cancelAction).help("返回（Esc）")
            Spacer()
        }
        .padding(.horizontal, 20).padding(.vertical, 8).background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func overview(_ component: ComponentManifest, _ row: ComponentRow) -> some View {
        Section {
            Toggle(isOn: Binding(get: { row.isOn }, set: { on in Task { await model.setComponent(id, on: on) } })) {
                Text("启用「\(component.title)」")
                if !component.summary.isEmpty { Text(component.summary) }
            }.disabled(!row.canSwitch)
            LabeledContent("状态") { StatusLabel(row: row) }
            if let plugin = model.plugin(of: id), !plugin.isSingle, !plugin.isOn {
                Text("插件「\(plugin.title)」整个关着。在这里打开，就只启用「\(component.title)」。").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func issues(_ row: ComponentRow) -> some View {
        if !row.issues.isEmpty {
            Section("需要处理") {
                ForEach(row.issues, id: \.self) { issue in
                    switch issue {
                    case .releaseFailed(let text):
                        line("没有停干净", "\(text)。放干净之前不能重新打开。", isFault: true) {
                            Button("重新释放") { Task { await model.retryRelease(id) } }.disabled(row.isBusy)
                        }
                    case .preferences(let backedUp):
                        line("原设置无法读取", backedUp ? "已保留备份，现在用的是新设置。" : "已暂用默认值，原来的数据还在。", isFault: true) {
                            Button("仅重置该项…") { Task { await model.resetPreferences(id) } }.disabled(row.isBusy)
                        }
                    case .permission(let permission):
                        line("还没有允许「\(permission.title)」", "第一次用到时会先说明用途再请求，也可以现在就去打开。", isFault: false) {
                            Button("打开系统设置") { model.openSettings(permission) }
                        }
                    case .setup(let text): line("还没有配置", text, isFault: false) { EmptyView() }
                    case .failure(let action, let text):
                        line("「\(model.catalog.action(action)?.title ?? action.rawValue)」上次没有完成", text, isFault: true) {
                            Button("知道了") { model.clearFailure(of: id) }
                        }
                    }
                }
            }
        }
    }
    private func line(_ title: String, _ text: String, isFault: Bool, @ViewBuilder button: () -> some View) -> some View {
        LabeledContent(content: button) {
            Label {
                VStack(alignment: .leading, spacing: 2) { Text(title); Text(text).font(.callout).foregroundStyle(.secondary) }
            } icon: {
                Image(systemName: isFault ? "exclamationmark.triangle.fill" : "info.circle").foregroundStyle(isFault ? .orange : .secondary)
                    .accessibilityHidden(true)
            }
        }
    }

    private func actions(_ component: ComponentManifest, _ row: ComponentRow) -> some View {
        Section("命令") {
            ForEach(component.actions.filter { !$0.entries.isEmpty }) { action in
                LabeledContent {
                    HStack(spacing: 12) {
                        if let shortcut = model.shortcut(of: action) { Text(shortcut.text).accessibilityLabel(shortcut.spoken) }
                        if row.isOn, !model.isRecovering { Text(state(of: action)) }
                    }.foregroundStyle(.secondary)
                } label: { Label(action.title, systemImage: action.symbol) }
            }
            if component.actions.contains(where: model.hotkeys.isBindable) {
                LabeledContent("快捷键") {
                    Button("设置快捷键…") { model.openShortcuts(id) }.accessibilityLabel("设置「\(component.title)」的快捷键")
                }
            }
        }
    }
    private func state(of action: ActionDescriptor) -> String {
        switch model.reason(for: action) {
        case nil: "可用"
        case .missing: "缺少搭配的功能"
        case .needsSetup: "待配置"
        case .busy: "正在使用中"
        case .stale: "目前不适用"
        default: "目前不可用"
        }
    }

    @ViewBuilder private func partners(_ component: ComponentManifest) -> some View {
        let partners = model.partners(of: component)
        if !partners.isEmpty {
            Section("搭配使用") {
                ForEach(partners, id: \.title) { partner in
                    LabeledContent { Text(partner.isOn ? "已启用" : "未启用").foregroundStyle(.secondary) } label: {
                        Text(partner.title)
                        Text(partner.isRequired ? "部分命令需要它" : "可选，不开也能使用")
                    }
                }
            }
        }
    }

    @ViewBuilder private func permissions(_ component: ComponentManifest) -> some View {
        if !component.permissions.isEmpty {
            Section("权限") {
                ForEach(component.permissions.sorted { $0.key.rawValue < $1.key.rawValue }, id: \.key) { permission, reason in
                    LabeledContent {
                        Text(model.isGranted(permission) ? "已允许" : "未允许").foregroundStyle(.secondary)
                        Button("打开系统设置") { model.openSettings(permission) }.accessibilityLabel("在系统设置里管理「\(permission.title)」")
                    } label: { Text(permission.title); Text(reason) }
                }
            }
        }
    }

    private func usage(_ component: ComponentManifest, _ row: ComponentRow) -> some View {
        Section {
            ForEach(model.holdings) { holding in
                LabeledContent {
                    if holding.bytes > 0 { Text(holding.bytes.formatted(.byteCount(style: .memory))).foregroundStyle(.secondary) }
                } label: {
                    Text(holding.label)
                    if let note = note(holding) { Text(note) }
                }
            }
            if model.holdings.isEmpty { Text(row.isRunning ? "已载入，没有占用资源" : "没有占用资源").foregroundStyle(.secondary) }
            LabeledContent("后台活动") { Text(component.background ?? "没有").foregroundStyle(.secondary) }
        } header: { Text("正在占用") }
    }
    private func note(_ holding: PluginHolding) -> String? {
        switch holding.stage {
        case .cleaning: "正在清理"
        case .cleanupFailed: "清理没有成功，可以重新释放"
        case .held: holding.sharedWith.isEmpty ? nil : "与「\(holding.sharedWith.joined(separator: "」「"))」共用"
        }
    }

    @ViewBuilder private func data(_ component: ComponentManifest, _ row: ComponentRow) -> some View {
        let hasPreferences = model.hasPreferences(component)
        if !component.storedData.isEmpty || hasPreferences {
            Section("数据与偏好") {
                if !component.storedData.isEmpty {
                    LabeledContent {
                        Text(model.dataBytes.map { $0.formatted(.byteCount(style: .file)) } ?? "正在计算…").foregroundStyle(.secondary)
                        Button("清除数据…") { Task { await model.eraseData(id) } }.disabled(row.isBusy || model.dataBytes ?? 0 == 0)
                    } label: { Text("保存在本机的数据"); Text(component.storedData.joined(separator: "、")) }
                }
                if hasPreferences {
                    LabeledContent {
                        Button("重置偏好…") { Task { await model.resetPreferences(id) } }.disabled(row.isBusy)
                    } label: { Text("偏好设置"); Text("只恢复默认值，不删除数据") }
                }
            }
        }
    }

    /// 出错的已经列在「需要处理」里，这里只放其余原因（占用、目标变化等）。
    @ViewBuilder private var lastFailure: some View {
        if let failure = model.lastFailure(of: id), !isFault(failure.error) {
            Section("最近一次没有完成") {
                LabeledContent {
                    Button("清除") { model.clearFailure(of: id) }.accessibilityLabel("清除这条记录")
                } label: { Text(failure.action); Text(FailureNotice.text(for: failure.error, in: model.catalog)) }
            }
        }
    }
    private func isFault(_ error: ActionError) -> Bool { if case .failed = error { true } else { false } }
}
