import AppKit
import AppWords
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
            PageHeader(tr("服务")) {
                Button { model.add() } label: { Label(tr("添加…"), systemImage: "plus") }.controlSize(.large).disabled(model.kinds.isEmpty)
            }
            ScrollView {
                VStack(spacing: cardGroupSpacing) {
                    CardGroup {
                        SettingsRow(.item, tr("只用系统自带")) {
                            HeaderSwitch(name: tr("只用系统自带"), isOn: model.isSystemOnly, isEnabled: true) { model.setSystemOnly(!model.isSystemOnly) }.fixedSize()
                        } detail: { Text(Words.list(model.purposes.map(\.title))) }
                    }
                    if !model.preferences.isEmpty { CardGroup(tr("首选")) { ForEach(model.preferences) { preference($0) } } }
                    if !model.entries.isEmpty {
                        KeyboardRows(name: tr("已添加"), ids: model.entries.map(\.id), selection: $selection, act: act) { cursor in
                            CardGroup(tr("已添加")) { ForEach(model.entries) { item in
                                VStack(spacing: 0) {
                                    entry(item, cursor)
                                    if item.skipsReview { unasked(item) }
                                }
                            } }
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
        guard let landing = center.takeLanding(on: "services") else { return }
        model.reveal(landing.anchor)
        if let kinds = landing.adding { model.add(for: landing.anchor, only: kinds) }
    }

    // MARK: 首选

    private func preference(_ row: ProviderSettingsModel.Preference) -> some View {
        let isTesting = model.testing == row.id
        // 放不下时先收菜单，再省「测试中」的字：状态与「停止」比名称要紧。
        return SettingsRow(.item, row.id.title, symbol: row.id.symbol, minHeight: 42) {
            if isTesting {
                ViewThatFits(in: .horizontal) {
                    StatusMark(.busy, tr("测试中")).fixedSize()
                    StatusMark(.busy).help(tr("测试中")).accessibilityLabel(tr("测试中")).accessibilityHint("")
                }.layoutPriority(0.5)
                Button(tr("停止"), action: model.cancelTrial).controlSize(.large).fixedSize().layoutPriority(0.5)
            } else if let trouble = row.trouble { StatusMark(.failure, trouble).layoutPriority(0.5) }
            Shrinkable(least: isTesting ? 100 : 88) {
                ChoiceMenu(tr("\(row.id.title.spaced)首选服务"), row.choices.map(item), selection: .some(row.selected)) { model.choose($0, for: row.id) }.controlSize(.large).disabled(isTesting)
            }.layoutPriority(0.25).help(row.choices.first { $0.id == row.selected }?.title ?? "").accessibilityHint("")
        }
        .overlay { if model.revealed == row.id { RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: 2).allowsHitTesting(false) } }
    }
    private func item(_ choice: ProviderChoice) -> ChoiceItem<ServiceID?> {
        var note: String?, isEnabled = true
        if case .blocked(let reason) = choice.state { note = reason; isEnabled = false }
        return ChoiceItem(choice.id, choice.title, symbol: choice.symbol, note: note, isEnabled: isEnabled)
    }

    // MARK: 已添加

    /// 状态列随最宽的那个字放宽，中文都在 76 以内。再宽就截断，免得挤掉名称，全文在提示里。
    private var statusWidth: CGFloat { model.entries.map { ProviderStatus(connection: $0.connection, capability: $0.capability, hasAppSecret: $0.service.kind.hasAppSecret).width }.reduce(76, max) }
    private func entry(_ entry: ProviderEntry, _ cursor: RowCursor) -> some View {
        Button { model.edit(entry.id) } label: {
            SettingsRow(.component, entry.service.name, symbol: entry.symbol) {
                Image(systemName: entry.service.purpose.symbol).font(.system(size: 12)).foregroundStyle(.quiet)
                    .frame(width: max(24, 58 - (statusWidth - 76)), alignment: .leading).accessibilityLabel(tr("用于\(entry.service.purpose.title.spacedBefore)"))
                ProviderStatus(connection: entry.connection, capability: entry.capability, hasAppSecret: entry.service.kind.hasAppSecret).frame(width: statusWidth, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(.quiet).frame(width: 14, alignment: .trailing).accessibilityHidden(true)
            } detail: { HostText(host: entry.service.endpoint.host) }
                .lineLimit(1).contentShape(.rect)
                .background { if cursor.current == AnyHashable(entry.id) { SelectedRowFill(isFocused: true).padding(2) } }
        }
        .buttonStyle(.plain)
        .help("\(entry.service.name)\n\(entry.service.endpoint.host)")   // 窗口窄时两样都可能截断
        .accessibilityElement(children: .combine).accessibilityHint("")   // 悬停的字旁白已经念过
    }
    /// 只能收回，打开要在确认框里勾。
    private func unasked(_ entry: ProviderEntry) -> some View {
        SettingsRow(.action, tr("发送前不再询问")) { Button(tr("恢复询问")) { model.askAgain(entry.id) }.fixedSize() }
            .padding(.bottom, 5)
            .accessibilityElement(children: .contain).accessibilityLabel(entry.service.name)
    }
    private func act(_ press: KeyPress, _ id: AnyHashable) -> Bool {
        guard press.key == .return || press.key == .space, let id = id.base as? ServiceID else { return false }
        model.edit(id)
        return true
    }
}

/// 名称后面的网址。英文的名称与状态都长，窗口窄时只剩一丝，露半个字不如不画，全文在整行的提示里。中文照旧截断。
struct HostText: View {
    let host: String
    var canHide = Words.language != .zhHans
    var body: some View {
        if canHide {
            ViewThatFits(in: .horizontal) {
                Text(host)
                Text(host).frame(minWidth: 40, idealWidth: 40, maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: 0, height: 0).accessibilityElement().accessibilityLabel(host)   // 不画也照念
            }
        } else { Text(host) }
    }
}

/// 平时照内容的宽，放不下就收窄，最窄到 `least`。系统的弹出菜单自己会撑满给它的宽，只能 `fixedSize`，收不了。
private struct Shrinkable: Layout {
    let least: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews[0].sizeThatFits(.unspecified)
        return CGSize(width: min(ideal.width, max(least, proposal.width ?? .infinity)), height: ideal.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
}

/// 一份服务现在的状态，只显示一个。连接在前：密钥不对时，能不能用无从谈起。
struct ProviderStatus: View {
    let connection: ConnectionState, capability: CapabilityState
    var hasAppSecret = false
    private var invalidKey: String { hasAppSecret ? tr(key: .init("secret.app.invalid", defaultValue: "密钥无效", comment: "有道的那一格叫 App Secret")) : tr("密钥无效") }
    var body: some View {
        switch (connection, capability) {
        case (.invalidKey, _): StatusMark(.failure, invalidKey)
        case (.needsRetest, _): plain(tr("要重新测试"))
        case (_, .incompatible(let reason)): plain(reason.text)
        case (_, .verified): VerifiedMark()
        case (_, .claimed): plain(tr("厂商称支持"))
        case (_, .untested): plain(tr("未测试"))
        }
    }
    /// 一行写得下要多宽，最多 124。认不出的旧原因不知道多长，不算。
    var width: CGFloat {
        let (text, mark): (String, CGFloat) = switch (connection, capability) {
        case (.invalidKey, _): (invalidKey, 20)
        case (.needsRetest, _): (tr("要重新测试"), 0)
        case (_, .incompatible(.other)): ("", 0)
        case (_, .incompatible(let reason)): (reason.text, 0)
        case (_, .verified): (tr("已验证"), 17)
        case (_, .claimed): (tr("厂商称支持"), 0)
        case (_, .untested): (tr("未测试"), 0)
        }
        return min(textWidth(text, .systemFont(ofSize: 12, weight: .medium)) + mark, 124)
    }
    private func plain(_ text: String) -> some View { Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(.quiet).lineLimit(1).help(text) }
}
struct VerifiedMark: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark").accessibilityHidden(true)
            Text(tr("已验证"))
        }.font(.system(size: 12, weight: .medium)).foregroundStyle(.success)
    }
}
