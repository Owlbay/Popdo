import AppKit
import SearchCommon
import SwiftUI

/// 「添加目录」（画板 BaseFolderAdd）。点「添加并扫描」才写下，取消什么都不留。
struct AddFolderSheet: View {
    /// 与键帽同一个底色；`Look` 没有公开它。
    private static let fill = Color(nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 0x39 / 255, green: 0x39 / 255, blue: 0x3C / 255, alpha: 1) : NSColor(srgbRed: 0xEC / 255, green: 0xEC / 255, blue: 0xEA / 255, alpha: 1)
    })
    @Bindable var model: FoldersModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("添加目录").font(.system(size: 15, weight: .semibold)).frame(minHeight: 21).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) { label("目录"); folder }
                HStack(alignment: .top, spacing: 12) {
                    label("不查找").padding(.top, 4)
                    ExcludeEditor(rules: Binding { model.draft?.excludes ?? [] } set: { model.draft?.excludes = $0 })
                }
                Text("「不查找」对所有目录生效。\n会收录 Spotlight 里排除的位置。只记文件名，不记正文。").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("取消") { model.draft = nil }.keyboardShortcut(.cancelAction)
                Button("添加并扫描") { model.commit() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(model.draft?.folder == nil)
            }.controlSize(.large)
        }
        .padding(20).frame(width: 460)
    }
    private func label(_ text: String) -> some View { Text(text).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 52, alignment: .leading) }
    private var folder: some View {
        Button { model.choose() } label: {
            HStack(spacing: 8) {
                Text(model.draft?.folder.map { FolderNames.text($0.path) } ?? "选择…").font(.system(size: 13)).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .padding(EdgeInsets(top: 0, leading: 11, bottom: 0, trailing: 8)).frame(width: 356, height: 28)
            .background(Self.fill, in: .rect(cornerRadius: 7)).contentShape(.rect(cornerRadius: 7))
        }.buttonStyle(.plain).accessibilityLabel("目录").accessibilityValue(model.draft?.folder?.path ?? "没有选")
    }
}
