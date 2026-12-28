import AppKit
import AppWords
import Contracts
import Look
import PluginRuntime

/// 关闭、清除、重置、退出用到的全部提示窗。只管文字与按钮，怎么弹由调用方决定。
@MainActor enum PluginCenterDialogs {
    typealias Ask = @MainActor (NSAlert) async -> NSApplication.ModalResponse
    typealias Unsaved = (component: ComponentID, item: UnsavedItem)
    typealias Answers = [ContentVersion: UnsavedDecision]

    /// 为什么要问未保存的内容，由发起方在动手前记下。跟着任务走，几处同时在关也不会串；没有记的就是退出。
    @TaskLocal static var occasion = UnsavedOccasion.quitting

    /// 关闭或退出前问一次（PLG-03）。只有一项就单独问；有几项时，关闭功能直接逐项处理，退出先总的问一句。返回 nil 即取消，一项都不丢。
    /// - Parameter each: 逐项处理的窗。
    static func askUnsaved(_ items: [Unsaved], in catalog: Catalog, ask: Ask, each: ([Unsaved], UnsavedOccasion) async -> Answers?) async -> Answers? {
        func all(_ decision: UnsavedDecision) -> Answers { Dictionary(items.map { ($0.item.id, decision) }, uniquingKeysWith: { first, _ in first }) }
        let isSingle = items.count == 1
        if isSingle || occasion == .quitting {
            switch await ask(isSingle ? unsaved(items[0].item) : unsaved(items, in: catalog)) {
            case save where isSingle: return all(.save)
            case save: break
            case discard: return all(.discard)
            default: return nil
            }
        }
        return await each(items, occasion)
    }
    /// 询问的两个答案。按按钮自带的标记认，换次序也不会把「不保存」当成保存、把「取消」当成丢弃。
    private static let save = NSApplication.ModalResponse(rawValue: 1), discard = NSApplication.ModalResponse(rawValue: 2)
    private static func unsaved(_ items: [Unsaved], in catalog: Catalog) -> NSAlert {
        let alert = make(tr("退出前保存？"), UnsavedSheet.summary(items, in: catalog))
        alert.addButton(withTitle: tr("逐项保存…")).tag = save.rawValue
        addCancel(to: alert)
        addDestructive(tr("不保存"), to: alert).tag = discard.rawValue
        return alert
    }
    private static func unsaved(_ item: UnsavedItem) -> NSAlert {
        let alert = make(tr("保存「\(item.title)」？"), tr("不保存就会丢失。"))
        alert.addButton(withTitle: tr("保存…")).tag = save.rawValue
        addCancel(to: alert)
        addDestructive(tr("不保存"), to: alert).tag = discard.rawValue
        return alert
    }

    static func erase(_ component: ComponentManifest, bytes: Int, isOn: Bool) -> NSAlert {
        let items = Words.list(component.erasable), size = Words.size(bytes)
        let alert = make(tr("清除「\(component.title)」的数据？"), isOn ? tr("\(items)，共 \(size)。会先关闭\(component.title.spacedBefore)。") : tr("\(items)，共 \(size)。"))
        addDestructive(tr("清除"), to: alert)
        addCancel(to: alert)
        return alert
    }
    static func reset(_ id: ComponentID, _ name: String) -> NSAlert {
        // 它的保存时间和上限跟着历史库走，有历史时重置改不了，不说就与「回到默认」相反。
        let isKept = id == "clipboard.history"
        return reset(tr("重置「\(name)」的设置？"), keeps: isKept ? tr("设置回到默认，它的窗口会关闭。快捷键不变，已有历史的保存时间和上限不变。") : tr("设置回到默认，它的窗口会关闭。快捷键不变。"))
    }
    static func reset(_ title: String, keeps: String) -> NSAlert {
        let alert = make(title, keeps)
        addDestructive(tr("重置"), to: alert)
        addCancel(to: alert)
        return alert
    }
    static func failure(_ title: String, _ text: String) -> NSAlert {
        let alert = warning(title, text)
        addClose(to: alert)
        return alert
    }
    /// 失败提示的样子：红色三角、标题、一句原因。原因照原样显示，不补标点。按钮由调用方加。
    static func warning(_ title: String, _ text: String) -> NSAlert {
        let alert = make(title, text)
        alert.icon = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: tr("出错"))?
            .withSymbolConfiguration(.init(pointSize: 40, weight: .regular).applying(.init(paletteColors: [.failure])))
        return alert
    }
    /// 唯一的按钮：回车仍是它，Esc 另挂在一颗看不见的按钮上（一颗按钮只能有一个按键）。
    static func addClose(to alert: NSAlert) {
        let close = alert.addButton(withTitle: tr("关闭"))
        alert.layout()
        let escape = NSButton(title: "", target: close, action: #selector(NSButton.performClick(_:)))
        escape.frame = .zero
        escape.isTransparent = true   // 零尺寸的按钮系统仍会画出一小块底，要整个不画
        escape.keyEquivalent = "\u{1B}"
        escape.refusesFirstResponder = true
        escape.setAccessibilityElement(false)
        alert.window.contentView?.addSubview(escape)
    }

    private static func make(_ title: String, _ text: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title; alert.informativeText = text
        alert.icon = NSApp.applicationIconImage   // macOS 27 起默认的应用图标不显示，要明给
        return alert
    }
    /// 不做回车的默认按钮，免得连按回车把内容丢了；用与系统相同的 ⌘⌫。
    @discardableResult private static func addDestructive(_ title: String, to alert: NSAlert) -> NSButton {
        let button = alert.addButton(withTitle: title)
        button.hasDestructiveAction = true
        button.keyEquivalent = "\u{8}"; button.keyEquivalentModifierMask = .command
        button.toolTip = "⌘⌫"
        return button
    }
    /// NSAlert 只给英文 Cancel 自动配 Esc，中文标题要自己写。
    private static func addCancel(to alert: NSAlert) { alert.addButton(withTitle: tr("取消")).keyEquivalent = "\u{1B}" }
}
