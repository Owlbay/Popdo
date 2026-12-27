import Look
import SearchCommon
import SwiftUI
import Words

/// 「添加目录」（画板 BaseFolderAdd）。点「添加并扫描」才写下，取消什么都不留。
struct AddFolderSheet: View {
    @Bindable var model: FoldersModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("添加目录")).font(.system(size: 15, weight: .semibold)).frame(minHeight: 21).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 14) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
                    GridRow { label(tr(key: .init("folder.one", defaultValue: "目录", comment: "「添加目录」里选哪一个文件夹"))); folder }
                    GridRow(alignment: .top) {
                        label(tr("不查找")).padding(.top, 4)
                        ExcludeEditor(rules: Binding { model.draft?.excludes ?? [] } set: { model.draft?.excludes = $0 })
                    }
                }
                Text(model.skipsCaches ? tr("「不查找」对所有目录生效。\n会收录 Spotlight 里排除的位置。只记文件名，不记正文。\n开发缓存会自动略过。") : tr("「不查找」对所有目录生效。\n会收录 Spotlight 里排除的位置。只记文件名，不记正文。")).font(.system(size: 12)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button(tr("取消")) { model.draft = nil }.keyboardShortcut(.cancelAction)
                Button(tr("添加并扫描")) { model.commit() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(model.draft?.folder == nil)
            }.controlSize(.large)
        }
        .padding(20).frame(width: 460).background(.page)
    }
    private func label(_ text: String) -> some View { Text(text).font(.system(size: 13)).foregroundStyle(.quiet).fixedSize().frame(minWidth: 52, alignment: .leading) }
    private var folder: some View {
        Button { model.choose() } label: {
            HStack(spacing: 8) {
                Text(model.draft?.folder.map { FolderNames.text($0.path) } ?? tr("选择…")).font(.system(size: 13)).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10)).foregroundStyle(.quiet)
            }
            .padding(EdgeInsets(top: 0, leading: 11, bottom: 0, trailing: 8)).frame(maxWidth: .infinity).frame(height: 28)
            .background(Color.control, in: .rect(cornerRadius: 7)).contentShape(.rect(cornerRadius: 7))
        }.buttonStyle(.plain).accessibilityLabel(tr(key: .init("folder.one", defaultValue: "目录", comment: "「添加目录」里选哪一个文件夹"))).accessibilityValue(model.draft?.folder?.path ?? tr("没有选"))
    }
}
