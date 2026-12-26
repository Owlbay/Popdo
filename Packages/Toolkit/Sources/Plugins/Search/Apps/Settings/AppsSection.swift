import Contracts
import Look
import SearchCommon
import SwiftUI
import Words

/// 「应用」组件行下面的三行（画板 BaseSettingsSearch）。
public struct AppsSection: View {
    @State private var model: AppsSettingsModel
    public init(context: SettingsContext) { _model = State(initialValue: AppsSettingsModel(context: context)) }
    init(model: AppsSettingsModel) { _model = State(initialValue: model) }

    public var body: some View {
        VStack(spacing: 0) {
            row(tr("应用文件夹"), manage: tr("管理应用文件夹"), count: 3 + model.settings.folders.count, open: model.openFolders)
            row(tr("别名"), manage: tr("管理别名"), count: model.settings.aliases.count, open: model.openAliases)
            OpenCountsRow(clearLabel: tr("清除应用的打开次数"), isOn: $model.putsFrequentFirst, isEmpty: model.settings.opens.isEmpty, clear: model.clearOpens)
        }
        .id(AppsReveal.anchor)   // 从搜索面板跳来时页面滚到这里
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .folders: AppFoldersSheet(model: model)
            case .aliases: AliasSheet(model: model)
            }
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }
    private func row(_ title: String, manage: String, count: Int, open: @escaping () -> Void) -> some View {
        SettingsRow(.action, title, minHeight: 36) {
            Text(tr("\(count) 个")).foregroundStyle(.quiet)
            Button(tr("管理…"), action: open).controlSize(.large).accessibilityLabel(manage)
        }
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

/// 两扇面板共用的框：标题、内容、底部按钮。
struct AppsSheet<Content: View, Buttons: View>: View {
    let title: String, width: CGFloat
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.system(size: 15, weight: .semibold)).frame(minHeight: 21).accessibilityAddTraits(.isHeader)
            content
            HStack(spacing: 8) { buttons }.controlSize(.large)
        }
        .padding(20).frame(width: width).background(.page)
    }
}
/// 卡片里的行。多了只在卡片里滚动，底部的按钮始终按得到。
struct AppsSheetRows<Row: View>: View {
    static var visible: Int { 8 }
    let count: Int
    @ViewBuilder let rows: Row

    var body: some View {
        if count > Self.visible { ScrollView { CardGroup { rows } }.frame(height: CGFloat(Self.visible) * 51 + 25) } else { CardGroup { rows } }
    }
}
/// 图标、名称与小字、靠右的控件，高 50。
struct AppsSheetRow<Icon: View, Trailing: View>: View {
    let title: String, text: String
    @ViewBuilder let icon: Icon
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            icon.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13)).lineLimit(1)
                Text(text).font(.system(size: 12)).foregroundStyle(.quiet).lineLimit(1).truncationMode(.middle).help(text)
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 14).frame(height: 50)
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}
/// 行尾只有图标的按钮。
struct AppsRowButton: View {
    let name: String, symbol: String, run: () -> Void
    var body: some View {
        Button(action: run) { Image(systemName: symbol).font(.system(size: 12)).frame(width: 28, height: 28).contentShape(.rect(cornerRadius: 8)) }
            .buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
}
