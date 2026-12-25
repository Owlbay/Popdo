import Contracts
import Look
import SearchCommon
import SwiftUI

/// 「文件」组件行下面的两行（画板 BaseSettingsSearch）。
public struct FilesSection: View {
    @State private var model: FilesSettingsModel
    public init(context: SettingsContext) { _model = State(initialValue: FilesSettingsModel(context: context)) }

    public var body: some View {
        VStack(spacing: 0) {
            SettingsRow(.action, "同时查正文", minHeight: 36) {
                Toggle("同时查正文", isOn: $model.searchesContent).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            OpenCountsRow("文件", isOn: $model.putsFrequentFirst, isEmpty: model.settings.opens.isEmpty, clear: model.clearOpens)
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }
}
