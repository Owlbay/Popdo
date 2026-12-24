import Contracts
import Look
import SwiftUI

/// 「文件」组件行下面的一行（画板 BaseSettingsSearch）。
public struct FilesSection: View {
    @State private var model: FilesSettingsModel
    public init(context: SettingsContext) { _model = State(initialValue: FilesSettingsModel(context: context)) }

    public var body: some View {
        SettingsRow(.action, "同时查正文") {
            Toggle("同时查正文", isOn: $model.searchesContent).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }
}
