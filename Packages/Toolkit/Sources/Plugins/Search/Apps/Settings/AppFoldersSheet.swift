import SwiftUI
import Words

/// 应用文件夹（画板 BaseAppFolders）。固定的三个画锁，用户加的能移除。
struct AppFoldersSheet: View {
    let model: AppsSettingsModel

    var body: some View {
        AppsSheet(title: tr("应用文件夹"), width: 460) {
            AppsSheetRows(count: model.folders.count) {
                ForEach(model.folders) { folder in
                    AppsSheetRow(title: folder.title, text: folder.count.map { tr("\($0) 个应用") } ?? " ") {
                        Image(systemName: "folder").font(.system(size: 13)).frame(width: 17).foregroundStyle(.quiet)
                    } trailing: {
                        if folder.isFixed {
                            Image(systemName: "lock").font(.system(size: 12)).foregroundStyle(.quiet).frame(width: 28).accessibilityLabel(tr("固定，不能移除"))
                        } else {
                            AppsRowButton(name: tr("移除「\(folder.title)」"), symbol: "minus") { model.removeFolder(folder.id) }
                        }
                    }
                }
            }
        } buttons: {
            Button { model.addFolder() } label: { Label(tr("添加…"), systemImage: "plus") }
            Button { model.refresh() } label: { Label(tr("刷新"), systemImage: "arrow.clockwise") }
            Spacer(minLength: 0)
            Button(tr("完成")) { model.sheet = nil }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
        .onExitCommand { model.sheet = nil }
    }
}
