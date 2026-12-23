import AppKit
import Look
import SwiftUI

struct FirstRunView: View {
    let model: FirstRunModel
    let start: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 14) {
                // 系统应用图标四周留白约一成，放大后抵掉，底板才是画板上的 48。
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 58, height: 58).padding(-5).accessibilityHidden(true)
                Text("一下").font(.system(size: 20, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                menuBar
            }
            CardGroup { ForEach(model.rows) { row($0) } }
            HStack {
                Spacer()
                Button(action: start) { Text("开始").font(.system(size: 14, weight: .medium)).padding(.horizontal, 10) }
                    .buttonStyle(.borderedProminent).controlSize(.extraLarge).keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 520)
        .background { KeyCapture(recorder: model.recorder) }
    }
    /// 图标在菜单栏的什么位置。
    private var menuBar: some View {
        HStack(spacing: 14) {
            Spacer(minLength: 0)
            Image(nsImage: BrandMark.template(size: 16)).foregroundStyle(.brandInk)
                .frame(width: 26, height: 22).background(.brandYellow, in: .rect(cornerRadius: 6))
            Image(systemName: "magnifyingglass").font(.system(size: 12))
            Text("9:41").font(.system(size: 12))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(width: 190, height: 30)
        .background(.quaternary, in: .rect(cornerRadius: 8))
        .accessibilityElement()
        .accessibilityLabel("图标在菜单栏右侧")
    }
    private func row(_ row: FirstRunModel.Row) -> some View {
        let draft = model.drafts[row.id]
        return SettingsRow(.item, row.title, minHeight: 42) {
            // 录入框和红框自己带说明，不再叠一句。
            if model.isBlocked(row.id), model.recorder.recording != row.id, model.recorder.failure?.id != row.id { KeyMessage("组合键不可用") }
            KeyField(title: row.title, id: row.id, binding: draft, recorder: model.recorder,
                     menu: [[.record(row.id, row.title, isBound: draft != nil, in: model.recorder)]])
            Toggle("开启\(row.title)", isOn: Binding(get: { model.isOn(row.id) }, set: { model.set(row.id, on: $0) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}
