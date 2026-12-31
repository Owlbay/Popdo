import Contracts
import Look
import SearchCommon
import SwiftUI
import Words

/// 「文件」组件行下面的几行（画板 BaseSettingsSearch、SearchExtraStates）。
public struct FilesSection: View {
    @State private var model: FilesSettingsModel
    public init(context: SettingsContext) { _model = State(initialValue: FilesSettingsModel(context: context)) }

    private var scopeHint: String {
        switch model.source {
        case .mixed: tr("同时查已添加的目录和 Spotlight。")
        case .indexFirst where model.settings.roots.isEmpty: tr("未添加目录时仅使用 Spotlight。")
        case .indexFirst: tr("已添加的目录命中不足 3 项时，再查 Spotlight。")
        case .indexOnly: model.settings.roots.isEmpty ? tr("请先在下方添加目录。") : tr("只查已添加的目录，不使用 Spotlight。")
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            SettingsRow(.action, tr("文件搜索来源"), minHeight: 36) {
                ChoiceMenu(tr("文件搜索来源"), [
                    ChoiceItem(.mixed, tr("混合搜索")),
                    ChoiceItem(.indexFirst, tr("独立索引优先")),
                    ChoiceItem(.indexOnly, tr("仅独立索引")),
                ], selection: model.source) { model.source = $0 }
                .controlSize(.large).fixedSize()
            }
            Text(scopeHint).font(.system(size: 12)).foregroundStyle(.quiet)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 41).padding(.trailing, 14).padding(.bottom, 6)
            SettingsRow(.action, tr("隐藏临时文件、日志和编译产物"), minHeight: 36) {
                Toggle(tr("隐藏临时文件、日志和编译产物"), isOn: $model.hidesGenerated).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            .help(tr("按名称搜索时略过这些文件。输入完整后缀或进入文件夹仍可查找。"))
            SettingsRow(.action, tr("同时查正文"), minHeight: 36) {
                Toggle(tr("同时查正文"), isOn: $model.searchesContent).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            .disabled(model.source == .indexOnly)
            SettingsRow(.action, tr("别名"), minHeight: 36) {
                Text(tr("\(model.settings.aliases.count) 个")).foregroundStyle(.quiet)
                Button(tr("管理…"), action: model.openAliases).controlSize(.large).accessibilityLabel(tr("管理文件夹别名"))
            }
            .accessibilityElement(children: .contain).accessibilityLabel(tr("文件夹别名"))
            OpenCountsRow(clearLabel: tr("清除文件的打开次数"), isOn: $model.putsFrequentFirst, isEmpty: model.settings.opens.isEmpty, clear: model.clearOpens)
            SettingsRow(.action, tr("终端应用"), minHeight: 36) {
                ChoiceMenu(tr("终端应用"), [ChoiceItem(nil, tr("终端"))] + (model.terminal.map { [ChoiceItem(.some($0.url), $0.title)] } ?? []), selection: .some(model.terminal?.url),
                           command: .init(tr("选其他应用…"), run: model.chooseTerminal), choose: model.setTerminal).controlSize(.large).fixedSize()
            }
        }
        .sheet(isPresented: $model.showsAliases) { FolderAliasSheet(model: model) }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }
}
