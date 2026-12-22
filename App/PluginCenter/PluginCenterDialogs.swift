import AppKit
import Contracts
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
        for (index, entry) in items.enumerated() {
            switch await ask(unsaved(entry, at: index, of: items.count, in: catalog)) {
            case .alertFirstButtonReturn: answers[entry.item.id] = .save
            case .alertSecondButtonReturn: answers[entry.item.id] = .discard
            default: return nil
            }
        }
        return answers
    }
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
    private static func unsaved(_ entry: Unsaved, at index: Int, of count: Int, in catalog: Catalog) -> NSAlert {
        let progress = count > 1 ? "第 \(index + 1) 项，共 \(count) 项。" : ""
        let alert = make("要保存「\(entry.item.title)」吗？", "\(progress)来自「\(name(entry.component, in: catalog))」。放弃后无法恢复。")
        alert.addButton(withTitle: "保存")
        addDestructive("放弃", to: alert)
        addCancel(to: alert)
        return alert
    }

    static func erase(_ component: ComponentManifest, bytes: Int, isOn: Bool) -> NSAlert {
        let list = component.storedData.map { "• \($0)" }.joined(separator: "\n")
        let alert = make("清除「\(component.title)」保存的数据？", """
        将删除以下内容，共 \(bytes.formatted(.byteCount(style: .file)))，无法恢复：
        \(list)

        \(isOn ? "会先停用「\(component.title)」，需要时可以再打开。" : "")你另存的文件、其他功能的数据和偏好设置都不受影响。
        """)
        addDestructive(isOn ? "停用并清除" : "清除", to: alert)
        addCancel(to: alert)
        return alert
    }
    /// - Parameter stopping: 正在运行、要先停下的组件名称；没在运行时为 nil。
    static func reset(_ title: String, stopping: String?) -> NSAlert {
        let effect = stopping.map { "会先停下正在运行的「\($0)」：它打开的窗口会关闭，进行中的操作会取消。重置后可以照常再用。" } ?? ""
        return reset(title, keeps: "\(effect)只影响这一项，它保存的数据、开关状态和其他功能都不变。", button: stopping == nil ? "重置" : "停下并重置")
    }
    static func reset(_ title: String, keeps: String, button: String = "重置") -> NSAlert {
        let alert = make("把\(title)恢复为默认？", keeps)
        addDestructive(button, to: alert)
        addCancel(to: alert)
        return alert
    }
    static func failure(_ title: String, _ text: String) -> NSAlert {
        let alert = make(title, text)
        alert.addButton(withTitle: "好")
        return alert
    }

    private static func name(_ id: ComponentID, in catalog: Catalog) -> String { catalog.component(id)?.title ?? id.rawValue }
    private static func make(_ title: String, _ text: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title; alert.informativeText = text
        return alert
    }
    /// 不做回车的默认按钮，免得连按回车把内容丢了；用与系统相同的 ⌘⌫。
    private static func addDestructive(_ title: String, to alert: NSAlert) {
        let button = alert.addButton(withTitle: title)
        button.hasDestructiveAction = true
        button.keyEquivalent = "\u{8}"; button.keyEquivalentModifierMask = .command
        button.toolTip = "⌘⌫"
    }
    /// NSAlert 只给英文 Cancel 自动配 Esc，中文标题要自己写。
    private static func addCancel(to alert: NSAlert) { alert.addButton(withTitle: "取消").keyEquivalent = "\u{1B}" }
}
