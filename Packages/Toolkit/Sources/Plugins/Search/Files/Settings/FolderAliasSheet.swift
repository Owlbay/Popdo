import Contracts
import Look
import SearchCommon
import SwiftUI
import Words

/// 文件夹别名（样子照画板 BaseAlias）。输入框失去焦点或回车就存，没有单独的保存。
struct FolderAliasSheet: View {
    @Bindable var model: FilesSettingsModel
    @FocusState private var focus: String?
    /// 多了只在卡片里滚，底部的按钮始终按得到。
    private static let visible = 8, row: CGFloat = 50

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("文件夹别名")).font(.system(size: 15, weight: .semibold)).frame(minHeight: 21).accessibilityAddTraits(.isHeader)
            if model.rows.count > Self.visible { ScrollView { rows }.frame(height: CGFloat(Self.visible) * (Self.row + 1) + Self.row / 2) } else if !model.rows.isEmpty { rows }
            if let note = model.aliasNote {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(.warning).accessibilityHidden(true)
                    Text(note).font(.system(size: 12))
                }
            }
            HStack(spacing: 8) {
                Button { model.addAliasFolder() } label: { Label(tr("添加文件夹…"), systemImage: "plus") }.disabled(model.isAliasFull).help(model.isAliasFull ? tr("先清除一个别名") : "")
                Spacer(minLength: 0)
                // 正在输入时回车是写下这一条，不关表单。
                Button(tr("完成")) { model.closeAliases() }.buttonStyle(.borderedProminent).keyboardShortcut(focus == nil ? .defaultAction : nil)
            }.controlSize(.large)
        }
        .padding(20).frame(width: 540).background(.page)
        .onExitCommand { model.closeAliases() }
        .onChange(of: focus) { old, new in
            if let old { model.commit(old) }
            if model.focus != new { model.focus = new }
        }
        .onChange(of: model.focus, initial: true) { if let id = model.focus, focus != id { focus = id } }
    }
    private var rows: some View { CardGroup { ForEach($model.rows) { row($0) } } }

    private func row(_ row: Binding<FilesSettingsModel.AliasRow>) -> some View {
        let value = row.wrappedValue, name = value.place.title, text = text(value)
        return HStack(spacing: 10) {
            Image(systemName: "folder").font(.system(size: 13)).frame(width: 17).foregroundStyle(.quiet).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 13)).lineLimit(1)
                Text(text).font(.system(size: 12)).foregroundStyle(.quiet).lineLimit(1).truncationMode(.middle).help(text)
            }
            Spacer(minLength: 0)
            TextField("", text: row.text).textFieldStyle(.roundedBorder).controlSize(.large).font(.system(size: 13)).frame(width: 96)
                .focused($focus, equals: value.id).onSubmit { model.commit(value.id) }
                .accessibilityLabel(tr("\(name)的别名"))
            Button { model.removeAlias(value.id) } label: { Image(systemName: "xmark").font(.system(size: 12)).frame(width: 28, height: 28).contentShape(.rect(cornerRadius: 8)) }
                .buttonStyle(.plain).help(tr("清除「\(name)」的别名")).accessibilityLabel(tr("清除「\(name)」的别名"))
        }
        .padding(.horizontal, 14).frame(height: Self.row)
        .accessibilityElement(children: .contain).accessibilityLabel(name)
    }
    private func text(_ row: FilesSettingsModel.AliasRow) -> String {
        switch row.state {
        case .here(let path): FolderNames.text((path as NSString).deletingLastPathComponent)
        case .gone: FileRows.lost
        case .offline: FileRows.offline
        case .denied: FileRows.denied
        }
    }
}
