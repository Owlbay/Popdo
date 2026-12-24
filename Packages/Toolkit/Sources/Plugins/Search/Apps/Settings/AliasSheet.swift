import AppKit
import Look
import SwiftUI
import UniformTypeIdentifiers

/// 别名（画板 BaseAlias）。输入框失去焦点或回车就存，没有单独的保存。
struct AliasSheet: View {
    @Bindable var model: AppsSettingsModel
    @FocusState private var focus: String?

    var body: some View {
        AppsSheet(title: "别名", width: 540) {
            if !model.rows.isEmpty { AppsSheetRows(count: model.rows.count) { ForEach($model.rows) { row($0) } } }
            if let text = model.duplicate {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(.warning).accessibilityHidden(true)
                    Text(text).font(.system(size: 12))
                }
            }
        } buttons: {
            Button { model.addApp() } label: { Label("添加应用…", systemImage: "plus") }
            Spacer(minLength: 0)
            // 正在输入时回车是写下这一条，不关面板。
            Button("完成") { model.closeAliases() }.buttonStyle(.borderedProminent).keyboardShortcut(focus == nil ? .defaultAction : nil)
        }
        .onExitCommand { model.closeAliases() }
        .onChange(of: focus) { old, new in
            if let old { model.commit(old) }
            if model.focus != new { model.focus = new }
        }
        .onChange(of: model.focus, initial: true) { if let id = model.focus, focus != id { focus = id } }
    }

    private func row(_ row: Binding<AppsSettingsModel.AliasRow>) -> some View {
        let value = row.wrappedValue
        return AppsSheetRow(title: value.name, text: text(value)) {
            AppIcon(path: value.state == .moved ? nil : value.path)
        } trailing: {
            if value.state == .moved { Button("重新关联…") { model.relink(value.path) }.controlSize(.large) }
            TextField("", text: row.text).textFieldStyle(.roundedBorder).controlSize(.large).font(.system(size: 13)).frame(width: 96)
                .focused($focus, equals: value.path).onSubmit { model.commit(value.path) }
                .accessibilityLabel("\(value.name)的别名")
            AppsRowButton(name: "清除「\(value.name)」的别名", symbol: "xmark") { model.remove(value.path) }
        }
    }
    private func text(_ row: AppsSettingsModel.AliasRow) -> String {
        switch row.state {
        case .here: row.place ?? " "
        case .outside: "不在应用文件夹里"
        case .moved: "应用已移走"
        }
    }
}

/// 应用图标；移走的画成通用图标，去掉颜色。
private struct AppIcon: View {
    let path: String?
    var body: some View {
        Image(nsImage: path.map(NSWorkspace.shared.icon(forFile:)) ?? NSWorkspace.shared.icon(for: .applicationBundle))
            .resizable().frame(width: 26, height: 26).saturation(path == nil ? 0 : 1)
    }
}
