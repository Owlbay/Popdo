import Contracts
import SwiftUI

/// 「开始使用」：菜单栏位置、建议热键与插件中心（HST-01）。首次启动时自动打开，不选任何东西直接关掉也能用。
struct WelcomePage: View {
    let center: any CommandCenter
    let shortcut: (ActionID) -> KeyCombo?
    let close: () -> Void

    var body: some View {
        Form {
            Section("从菜单栏开始") {
                Label {
                    Text("点屏幕右上角的这个图标，就能看到全部可用命令。")
                    Text("只用键盘时按 ⌃F8 移到菜单栏右侧，用方向键找到它，再按空格打开。")
                } icon: { Image(systemName: StatusMenu.symbol).accessibilityLabel("MacToolkit 菜单栏图标") }
                Label {
                    Text("看不到图标？")
                    Text("菜单栏放不下时系统会隐藏一部分图标。再次打开 MacToolkit 就会显示设置窗口。")
                } icon: { Image(systemName: "eye.slash").accessibilityHidden(true) }
                run("host.search", "打开搜索", prompt: "输入名称、别名或拼音首字母来执行命令")
            }
            Section("快捷键") {
                ForEach(center.catalog.actions.filter { $0.scope == .global && $0.suggestedKey != nil }) { action in
                    LabeledContent {
                        Text(shortcut(action.id)?.displayText ?? "未启用").foregroundStyle(.secondary)
                    } label: {
                        Text(action.title)
                        Text("建议 \(action.suggestedKey!.displayText)")
                    }
                }
                Text("不设快捷键也能使用全部命令。").foregroundStyle(.secondary)
            }
            Section("功能") {
                run("host.plugins", "打开插件中心", prompt: "查看有哪些功能，以及它们提供的命令")
            }
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Text("启动后不会自动读取剪贴板、录屏或联网。").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("完成", action: close).keyboardShortcut(.defaultAction)
            }.padding(16).background(.bar)
        }
    }
    private func run(_ action: ActionID, _ title: String, prompt: String) -> some View {
        LabeledContent(prompt) {
            Button(title) { _ = try? center.start(Invocation(action: action, source: .menu)) }
        }
    }
}
