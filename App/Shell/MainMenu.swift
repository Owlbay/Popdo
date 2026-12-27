import AppKit
import AppWords

/// 菜单栏应用不显示主菜单，但 ⌘C、⌘V、⌘A、⌘Z、⌘W 都靠它的菜单项分发；没有它，搜索框、设置页和画布都收不到。
/// 目标一律为 nil，走响应链：画布实现 `undo:`、`redo:`、`copy:` 即可，不另装按键监听。
@MainActor enum MainMenu {
    static func make() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title), holder = NSMenuItem()
            for (title, action, key) in items { menu.addItem(NSMenuItem(title: title, action: action, keyEquivalent: key)) }
            holder.submenu = menu
            bar.addItem(holder)
        }
        add("Popdo", [(tr("退出"), #selector(NSApplication.terminate(_:)), "q")])
        add(tr(key: .init("menu.edit", defaultValue: "编辑", comment: "菜单栏的「编辑」菜单")), [
            (tr("撤销"), Selector(("undo:")), "z"), (tr("重做"), Selector(("redo:")), "Z"),   // 大写即带 ⇧
            (tr("剪切"), #selector(NSText.cut(_:)), "x"), (tr("复制"), #selector(NSText.copy(_:)), "c"),
            (tr("粘贴"), #selector(NSText.paste(_:)), "v"), (tr("全选"), #selector(NSText.selectAll(_:)), "a"),
        ])
        add(tr(key: .init("window.one", defaultValue: "窗口", comment: "菜单栏的「窗口」菜单，或单独一扇窗")), [(tr("关闭窗口"), #selector(NSWindow.performClose(_:)), "w")])
        return bar
    }
}
