import Contracts
import Look
import SearchCommon
import SwiftUI

/// 「文件」组件行下面的三行（画板 BaseSettingsSearch）。
public struct FilesSection: View {
    @State private var model: FilesSettingsModel
    public init(context: SettingsContext) { _model = State(initialValue: FilesSettingsModel(context: context)) }

    public var body: some View {
        VStack(spacing: 0) {
            SettingsRow(.action, "同时查正文", minHeight: 36) {
                Toggle("同时查正文", isOn: $model.searchesContent).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            OpenCountsRow("文件", isOn: $model.putsFrequentFirst, isEmpty: model.settings.opens.isEmpty, clear: model.clearOpens)
            SettingsRow(.action, "终端应用", minHeight: 36) {
                ChoiceMenu("终端应用", [ChoiceItem(nil, "终端")] + (model.terminal.map { [ChoiceItem(.some($0.url), $0.title)] } ?? []), selection: .some(model.terminal?.url),
                           command: .init("选其他应用…", run: model.chooseTerminal), choose: model.setTerminal).controlSize(.large).fixedSize()
            }
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }
}
