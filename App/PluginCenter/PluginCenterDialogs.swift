import AppKit
import Contracts
import Look
import PluginRuntime

/// 插件中心用到的全部提示窗。只管文字与按钮，怎么弹由调用方决定。
@MainActor enum PluginCenterDialogs {
    typealias Ask = @MainActor (NSAlert) async -> NSApplication.ModalResponse
    typealias Unsaved = (component: ComponentID, item: UnsavedItem)

    /// 停用或退出前问一次（PLG-03）。先告知总数；返回 nil 即取消，一项都不丢。
    static func askUnsaved(_ items: [Unsaved], in catalog: Catalog, ask: Ask) async -> [ContentVersion: UnsavedDecision]? {
        func all(_ decision: UnsavedDecision) -> [ContentVersion: UnsavedDecision] {
            Dictionary(items.map { ($0.item.id, decision) }, uniquingKeysWith: { first, _ in first })
        }
        if items.count > 1 {
            switch await ask(unsaved(items, in: catalog)) {
            case .alertFirstButtonReturn: return all(.save)
            case .alertSecondButtonReturn: break
            case .alertThirdButtonReturn: return all(.discard)
            default: return nil
            }
        }
        var answers: [ContentVersion: UnsavedDecision] = [:]
        for entry in items {
            switch await ask(unsaved(entry.item)) {
            case save: answers[entry.item.id] = .save
            case discard: answers[entry.item.id] = .discard
            default: return nil
            }
        }
        return answers
    }
    /// 单项询问的两个答案。按按钮自带的标记认，换次序也不会把「不保存」当成保存、把「取消」当成丢弃。
    private static let save = NSApplication.ModalResponse(rawValue: 1), discard = NSApplication.ModalResponse(rawValue: 2)
    private static func unsaved(_ items: [Unsaved], in catalog: Catalog) -> NSAlert {
        let shown = items.prefix(8).map { "• \($0.item.title)（\(name($0.component, in: catalog))）" }
        let more = items.count > shown.count ? ["…以及另外 \(items.count - shown.count) 项"] : []
        let alert = make("有 \(items.count) 项未保存", (shown + more).joined(separator: "\n") + "\n\n放弃后无法恢复。取消则全部保持原样。")
        alert.addButton(withTitle: "全部保存")
        alert.addButton(withTitle: "逐项处理…")
        addDestructive("全部放弃", to: alert)
        addCancel(to: alert)
        return alert
    }
    private static func unsaved(_ item: UnsavedItem) -> NSAlert {
        let alert = make("保存「\(item.title)」？", "不保存就会丢失。")
        alert.addButton(withTitle: "保存…").tag = save.rawValue
        addCancel(to: alert)
        addDestructive("不保存", to: alert).tag = discard.rawValue
        return alert
    }

    static func erase(_ component: ComponentManifest, bytes: Int, isOn: Bool) -> NSAlert {
        let scope = "\(component.storedData.joined(separator: "、"))，共 \(bytes.formatted(.byteCount(style: .file)))。"
        let alert = make("清除「\(component.title)」的数据？", scope + (isOn ? "会先关闭\(component.title)。" : ""))
        addDestructive("清除", to: alert)
        addCancel(to: alert)
        return alert
    }
    static func reset(_ name: String) -> NSAlert { reset("「\(name)」的设置", keeps: "设置回到默认，它的窗口会关闭。快捷键不变。") }
    static func reset(_ title: String, keeps: String) -> NSAlert {
        let alert = make("重置\(title)？", keeps)
        addDestructive("重置", to: alert)
        addCancel(to: alert)
        return alert
    }
    static func failure(_ title: String, _ text: String) -> NSAlert {
        let alert = warning(title, text)
        addClose(to: alert)
        return alert
    }
    /// 失败提示的样子：红色三角、标题、一句原因。按钮由调用方加。
    static func warning(_ title: String, _ text: String) -> NSAlert {
        let alert = make(title, text.isEmpty || text.hasSuffix("。") ? text : text + "。")
        alert.icon = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "出错")?
            .withSymbolConfiguration(.init(pointSize: 40, weight: .regular).applying(.init(paletteColors: [.failure])))
        return alert
    }
    /// 唯一的按钮：回车仍是它，Esc 另挂在一颗看不见的按钮上（一颗按钮只能有一个按键）。
    static func addClose(to alert: NSAlert) {
        let close = alert.addButton(withTitle: "关闭")
        alert.layout()
        let escape = NSButton(title: "", target: close, action: #selector(NSButton.performClick(_:)))
        escape.frame = .zero
        escape.isTransparent = true   // 零尺寸的按钮系统仍会画出一小块底，要整个不画
        escape.keyEquivalent = "\u{1B}"
        escape.refusesFirstResponder = true
        escape.setAccessibilityElement(false)
        alert.window.contentView?.addSubview(escape)
    }

    private static func name(_ id: ComponentID, in catalog: Catalog) -> String { catalog.component(id)?.title ?? id.rawValue }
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
    private static func addCancel(to alert: NSAlert) { alert.addButton(withTitle: "取消").keyEquivalent = "\u{1B}" }
}
