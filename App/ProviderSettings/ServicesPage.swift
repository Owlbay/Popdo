import AppKit
import ExternalRequests
import Look
import Providers
import SwiftUI

/// 设置里的「服务」页（画板 LangServices、LangServicesLocal）。打开它不发任何请求（SVC-03）。
struct ServicesPage: View {
    @State private var model: ProviderSettingsModel
    private let center: PluginCenterModel
    /// 键盘停着的服务。
    @State private var selection: AnyHashable?

    init(directory: any ProviderDirectory, center: PluginCenterModel, ask: @escaping ProviderDialogs.Ask, window: @escaping () -> NSWindow?) {
        self.init(ProviderSettingsModel(directory: directory, ask: ask, window: window), center: center)
    }
    init(_ model: ProviderSettingsModel, center: PluginCenterModel) { _model = State(initialValue: model); self.center = center }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("服务") {
                Button { model.add() } label: { Label("添加…", systemImage: "plus") }.controlSize(.large).disabled(model.kinds.isEmpty)
            }
            ScrollView {
                VStack(spacing: cardGroupSpacing) {
                    CardGroup {
                        SettingsRow(.item, "只用系统自带") {
                            HeaderSwitch(name: "只用系统自带", isOn: model.isSystemOnly, isEnabled: true) { model.setSystemOnly(!model.isSystemOnly) }.fixedSize()
                        } detail: { Text(model.purposes.map(\.title).joined(separator: "、")) }
                    }
                    if !model.preferences.isEmpty { CardGroup("首选") { ForEach(model.preferences) { preference($0) } } }
                    if !model.entries.isEmpty {
                        KeyboardRows(name: "已添加", ids: model.entries.map(\.id), selection: $selection, act: act) { cursor in
                            CardGroup("已添加") { ForEach(model.entries) { entry($0, cursor) } }
                        }
                    }
                }
                .padding(EdgeInsets(top: 4, leading: 24, bottom: 24, trailing: 24))
            }
        }
        .sheet(item: Binding(get: { model.sheet }, set: { if $0 == nil { model.close() } })) { sheet in
            ProviderSheet(model: model, sheet: sheet).interactiveDismissDisabled()   // Esc 归表单里的「取消」「停止」
        }
        .onAppear { model.start(); land() }
        .onChange(of: center.landing) { land() }
        .onDisappear { model.stop() }
    }
    private func land() {
        if let landing = center.takeLanding(on: "services") { model.reveal(landing.anchor) }
    }

    // MARK: 首选

    private func preference(_ row: ProviderSettingsModel.Preference) -> some View {
        let isTesting = model.testing == row.id
        return SettingsRow(.item, row.id.title, symbol: row.id.symbol, minHeight: 42) {
            if isTesting {
                StatusMark(.busy, "测试中")
                Button("停止", action: model.cancelTrial).controlSize(.large)
            } else if let trouble = row.trouble { StatusMark(.failure, trouble) }
            ChoiceMenu("\(row.id.title)首选服务", row.choices.map(item), selection: .some(row.selected)) { model.choose($0, for: row.id) }.controlSize(.large).fixedSize().disabled(isTesting)
        }
        .overlay { if model.revealed == row.id { RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: 2).allowsHitTesting(false) } }
    }
    private func item(_ choice: ProviderChoice) -> ChoiceItem<ServiceID?> {
        var note: String?, isEnabled = true
        if case .blocked(let reason) = choice.state { note = reason; isEnabled = false }
        return ChoiceItem(choice.id, choice.title, symbol: choice.symbol, note: note, isEnabled: isEnabled)
    }

    // MARK: 已添加

    private func entry(_ entry: ProviderEntry, _ cursor: RowCursor) -> some View {
        Button { model.edit(entry.id) } label: {
            SettingsRow(.component, entry.service.name, symbol: entry.symbol) {
                Image(systemName: entry.service.purpose.symbol).font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .leading).accessibilityLabel("用于\(entry.service.purpose.title)")
                ProviderStatus(connection: entry.connection, capability: entry.capability).frame(width: 76, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 14, alignment: .trailing).accessibilityHidden(true)
            } detail: { Text(entry.service.endpoint.host) }
                .lineLimit(1).contentShape(.rect)
                .background { if cursor.current == AnyHashable(entry.id) { RoundedRectangle(cornerRadius: 8).fill(.tint.opacity(0.16)).padding(2) } }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
    private func act(_ press: KeyPress, _ id: AnyHashable) -> Bool {
        guard press.key == .return || press.key == .space, let id = id.base as? ServiceID else { return false }
        model.edit(id)
        return true
    }
}

/// 一份服务现在的状态，只显示一个。连接在前：密钥不对时，能不能用无从谈起。
struct ProviderStatus: View {
    let connection: ConnectionState, capability: CapabilityState
    var body: some View {
        switch (connection, capability) {
        case (.invalidKey, _): StatusMark(.failure, "密钥无效")
        case (.needsRetest, _): plain("要重新测试")
        case (_, .incompatible(let reason)): plain(reason)
        case (_, .verified): VerifiedMark()
        case (_, .claimed): plain("厂商称支持")
        case (_, .untested): plain("未测试")
        }
    }
    private func plain(_ text: String) -> some View { Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).help(text) }
}
struct VerifiedMark: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark").accessibilityHidden(true)
            Text("已验证")
        }.font(.system(size: 12, weight: .medium)).foregroundStyle(.success)
    }
}
