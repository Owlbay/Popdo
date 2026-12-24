import SwiftUI

/// 应用文件夹（画板 BaseAppFolders）。固定的三个画锁，用户加的能移除。
struct AppFoldersSheet: View {
    let model: AppsSettingsModel

    var body: some View {
        AppsSheet(title: "应用文件夹", width: 460) {
            AppsSheetRows(count: model.folders.count) {
                ForEach(model.folders) { folder in
                    AppsSheetRow(title: folder.title, text: folder.count.map { "\($0) 个应用" } ?? " ") {
                        Image(systemName: "folder").font(.system(size: 13)).frame(width: 17).foregroundStyle(.secondary)
                    } trailing: {
                        if folder.isFixed {
                            Image(systemName: "lock").font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 28).accessibilityLabel("固定，不能移除")
                        } else {
                            AppsRowButton(name: "移除「\(folder.title)」", symbol: "minus") { model.removeFolder(folder.id) }
                        }
                    }
                }
            }
        } buttons: {
            Button { model.addFolder() } label: { Label("添加…", systemImage: "plus") }
            Button { model.refresh() } label: { Label("刷新", systemImage: "arrow.clockwise") }
            Spacer(minLength: 0)
            Button("完成") { model.sheet = nil }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
        .onExitCommand { model.sheet = nil }
    }
}
