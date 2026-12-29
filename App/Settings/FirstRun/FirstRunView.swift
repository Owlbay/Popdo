import AppKit
import AppWords
import Contracts
import Look
import SwiftUI

struct FirstRunView: View {
    let model: FirstRunModel
    let start: () -> Void
    @State private var selection: AnyHashable?
    /// 再多就滚动，免得「开始」掉到屏幕外：窗口布局有 18 个。露出半行，看得出下面还有。
    private static let shown = 4, height: CGFloat = 42

    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 14) {
                // 系统应用图标四周留白约一成，放大后抵掉，底板才是画板上的 48。
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 58, height: 58).padding(-5).accessibilityHidden(true)
                Text(verbatim: "Popdo").font(.system(size: 20, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                menuBar
            }
            if !model.features.isEmpty { PurposeView(model: model) }
            if !model.rows.isEmpty { keys }
            HStack {
                if let isOn = model.checksUpdates {
                    Toggle(tr("自动检查更新"), isOn: Binding(get: { isOn }, set: { model.setChecksUpdates($0) })).toggleStyle(.checkbox).font(.system(size: 13))
                }
                Spacer()
                Button(action: start) { Text(tr("开始")).font(.system(size: 14, weight: .medium)).padding(.horizontal, 10) }
                    .buttonStyle(.borderedProminent).controlSize(.extraLarge).keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 520).fixedSize(horizontal: false, vertical: true)
        .background { KeyCapture(recorder: model.recorder) }
    }
    /// 图标在菜单栏的什么位置。
    private var menuBar: some View {
        HStack(spacing: 14) {
            Spacer(minLength: 0)
            Image(nsImage: BrandMark.template(size: 16)).foregroundStyle(.brandInk)
                .frame(width: 26, height: 22).background(.brandYellow, in: .rect(cornerRadius: 6))
            Image(systemName: "magnifyingglass").font(.system(size: 12))
            Text(verbatim: "9:41").font(.system(size: 12))
        }
        .foregroundStyle(.quiet)
        .padding(.horizontal, 12)
        .frame(width: 190, height: 30)
        .background(.quaternary, in: .rect(cornerRadius: 8))
        .accessibilityElement()
        .accessibilityLabel(tr("图标在菜单栏右侧"))
    }
    /// ↑↓ 走行，空格开关，⌃⏎ 录入，⌫ 清除。回车总是「开始」。
    @ViewBuilder private var keys: some View {
        let rows = model.rows, list = KeyboardRows(name: tr("快捷键"), ids: rows.map { AnyHashable($0.id) }, selection: $selection, act: act) { cursor in
            CardGroup { ForEach(rows) { row($0).row($0.id, cursor) } }
        }
        if rows.count <= Self.shown { list } else {
            ScrollViewReader { proxy in
                ScrollView { list }.scrollIndicators(.never).frame(height: ((CGFloat(Self.shown) - 0.5) * (Self.height + 1)).rounded()).clipShape(.rect(cornerRadius: 10))
                    .onChange(of: selection) { if let id = selection?.base as? ActionID { proxy.scrollTo(id) } }
            }
        }
    }
    private func act(_ press: KeyPress, _ row: AnyHashable) -> Bool {
        guard let id = row.base as? ActionID, let title = model.rows.first(where: { $0.id == id })?.title else { return false }
        switch press.key {
        case .space: model.set(id, on: !model.isOn(id))
        case .return where press.modifiers.contains(.control): model.recorder.begin(id, title)
        case "\u{7F}", .delete, .deleteForward: model.clear(id)   // ⌫ 实际送来的是 U+007F
        default: return false
        }
        return true
    }
    private func row(_ row: FirstRunModel.Row) -> some View {
        let draft = model.drafts[row.id]
        return SettingsRow(.item, row.title, minHeight: Self.height) {
            // 录入框和红框自己带说明，不再叠一句。
            if model.isBlocked(row.id), model.recorder.recording != row.id, model.recorder.failure?.id != row.id { KeyMessage(tr("组合键不可用")) }
            KeyField(title: row.title, id: row.id, binding: draft, recorder: model.recorder,
                     menu: [[.record(row.id, row.title, isBound: draft != nil, in: model.recorder)]])
            Toggle(tr("开启\(row.title.spacedBefore)"), isOn: Binding(get: { model.isOn(row.id) }, set: { model.set(row.id, on: $0) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}
