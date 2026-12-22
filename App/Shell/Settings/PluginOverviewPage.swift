import Contracts
import SwiftUI

/// 插件中心的只读概览，由 T03 换成带开关与状态的正式页面。
/// 全部内容来自清单，展示它不会创建任何业务实例（MOD-01）。
struct PluginOverviewPage: View {
    let catalog: Catalog

    var body: some View {
        if catalog.plugins.isEmpty && catalog.conflicts.isEmpty {
            ContentUnavailableView("还没有可用的插件", systemImage: "puzzlepiece",
                                   description: Text("这个版本只包含菜单栏、命令搜索和设置。"))
        } else {
            Form {
                ForEach(catalog.plugins, id: \.id) { plugin in
                    Section {
                        ForEach(plugin.components) { component in
                            LabeledContent {
                                Text(component.actions.filter { !$0.entries.isEmpty }.map(\.title).joined(separator: "、"))
                            } label: {
                                Text(component.title)
                                if !component.summary.isEmpty { Text(component.summary) }
                            }
                        }
                    } header: { Label(plugin.title, systemImage: plugin.symbol) }
                }
                if !catalog.conflicts.isEmpty {
                    Section("已隔离") {
                        ForEach(catalog.conflicts, id: \.self) { conflict in
                            Label {
                                Text(conflict.reason.explanation)
                                Text("\(conflict.id) · 来自 \(conflict.sources.joined(separator: "、"))").textSelection(.enabled)
                            } icon: { Image(systemName: "exclamationmark.triangle").accessibilityLabel("需要处理") }
                        }
                    }
                }
            }.formStyle(.grouped)
        }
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
