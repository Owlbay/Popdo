import AppWords
import Contracts
import Look
import SwiftUI

/// 第一次开启、默认又都关着的功能，由用户决定开哪几个（PLG-06）。
struct ChooseComponentsView: View {
    let plugin: PluginRow
    let open: (Set<ComponentID>) -> Void
    @State private var chosen: Set<ComponentID> = []
    @State private var selection: ComponentID?
    @FocusState private var isListFocused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("打开「\(plugin.title)」的哪些功能？")).font(.headline)
            List(plugin.components, selection: $selection) { row in
                Toggle(isOn: Binding(get: { chosen.contains(row.id) }, set: { _ in toggle(row.id) })) {
                    Text(row.title)
                    if !row.summary.isEmpty { Text(row.summary) }
                }.padding(.vertical, 3)
            }
            .listStyle(.bordered).scrollContentBackground(.hidden).frame(minHeight: 120)
            .focused($isListFocused)
            .accessibilityLabel(tr("可选功能"))
            .onKeyPress(.space) { selection.map(toggle); return selection == nil ? .ignored : .handled }
            HStack {
                Spacer()
                Button(tr("取消"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr(key: .init("feature.on", defaultValue: "打开", comment: "首次开启功能时勾完组件后的按钮"))) { open(chosen); dismiss() }.keyboardShortcut(.defaultAction).disabled(chosen.isEmpty)
            }
        }
        .padding(20).frame(width: 420).background(.page)
        .onAppear { selection = plugin.components.first?.id; isListFocused = true }
    }
    private func toggle(_ id: ComponentID) { if chosen.remove(id) == nil { chosen.insert(id) } }
}
