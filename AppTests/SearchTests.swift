import AppKit
import Contracts
@testable import MacToolkit
import SwiftUI
import Testing

@MainActor @Suite struct 搜索规则 {
    let a = ManualSource("a"), b = ManualSource("b")
    func model() -> SearchModel { let model = SearchModel(sources: [a, b]); model.open(); return model }
    func ids(_ model: SearchModel) -> [String] { model.rows.map { "\($0.id.source).\($0.id.item)" } }

    @Test func 只接受最新一次查询的结果() {
        let model = model()
        model.type("旧"); model.type("新")
        a.update[2](.finished([item("新")]))
        a.update[1](.finished([item("旧")]))                              // 乱序：旧查询后到
        a.update[0](.failed(.stale))
        #expect(ids(model) == ["a.新"] && model.query == "新" && model.failures.isEmpty)
        model.close()
        b.update[2](.finished([item("迟到")]))                            // 收起后到达
        #expect(model.rows.isEmpty && model.selection == nil && model.pending == nil)
    }

    @Test func 不同来源可以重名_同一来源重复只留一条() {
        let model = model()
        a.update[0](.finished([item("1"), item("1")])); b.update[0](.finished([item("1")]))
        #expect(ids(model) == ["a.1", "b.1"])
    }

    @Test func 迟到的结果不改变回车目标() {
        let model = model()
        b.update[0](.finished([item("1"), item("2")]))
        #expect(model.selection == .init(source: "b", item: "1"))
        model.move(1)
        a.update[0](.partial([item("x")])); a.update[0](.finished([item("x"), item("y")]))   // 排在前面的来源后到
        #expect(ids(model) == ["a.x", "a.y", "b.1", "b.2"] && model.selection == .init(source: "b", item: "2"))
    }

    @Test func 选中对象失效后禁用执行_不换成同一行的新对象() {
        let model = model()
        b.update[0](.finished([])); a.update[0](.finished([item("1"), item("2"), item("3")]))
        model.move(1)
        model.refresh()
        #expect(ids(model) == ["a.1", "a.2", "a.3"] && model.pending != nil)     // 刷新期间先保留
        a.update[1](.finished([item("1"), item("新"), item("3")]))
        #expect(ids(model) == ["a.1", "a.2", "a.新", "a.3"] && model.selected?.unavailable != nil && model.pending == nil)
        model.toggleActions(); #expect(model.actionIndex == nil)
        model.move(1)                                                     // 主动移开后才不再保留
        #expect(ids(model) == ["a.1", "a.新", "a.3"] && model.selection?.item == "新" && model.pending != nil)
    }

    @Test func 单一来源失败不清空其他来源_也不说没有匹配() {
        let model = model()
        model.type("词")
        a.update[1](.finished([item("1")])); b.update[1](.partial([item("2")])); b.update[1](.failed(.failed(.internalError, "磁盘未连接")))
        #expect(ids(model) == ["a.1", "b.2"] && model.failures.map(\.title) == ["b"] && !model.isLoading)
        model.type("无")
        a.update[2](.finished([])); #expect(!model.isEmptyResult && model.isLoading)
        b.update[2](.failed(.stale)); #expect(!model.isEmptyResult)       // 有来源没查成，不能断言没有
        model.type("空")
        a.update[3](.finished([])); b.update[3](.finished([])); #expect(model.isEmptyResult)
    }

    @Test func 动作层先返回上一层() {
        let model = model()
        a.update[0](.finished([item("1"), item("2")]))
        model.toggleActions(); model.move(1); model.move(5)
        #expect(model.actionIndex == 1 && model.pending?.title == "拷贝路径" && model.selection?.item == "1")
        #expect(model.back() && model.pending?.title == "打开" && !model.back())
        model.toggleActions(); model.type("改词"); #expect(model.actionIndex == nil)
    }

    @Test func 展开动作层后刷新_按标识找回动作_没有了就禁用执行() {
        func only(_ ids: String...) -> SearchItem {
            var item = item("1"); item.actions = ids.map { .init(id: $0, title: $0, symbol: "doc", run: {}) }
            return item
        }
        let model = model()
        a.update[0](.finished([only("open", "copy", "show")]))
        model.toggleActions(); model.move(1)
        model.refresh(); a.update[1](.finished([only("copy", "open")]))   // 换了次序，回车仍是原来那个
        #expect(model.actionIndex == 0 && model.pending?.id == "copy")
        model.refresh(); a.update[2](.finished([only("open")]))           // 没有了：不越界，也不改成执行默认动作
        #expect(model.isActionsOpen && model.actionIndex == nil && model.pending == nil && model.unavailable != nil)
        model.move(1); #expect(model.pending?.id == "open" && model.unavailable == nil)

        model.refresh(); a.update[3](.finished([only("open", "copy", "show")])); model.move(1)
        model.refresh(); a.update[4](.finished([only("open", "show")]))
        model.move(1); #expect(model.pending?.id == "show")               // 从原位继续，不跳过顶上来的动作
        model.refresh(); a.update[5](.partial([])); #expect(model.pending == nil)
        a.update[5](.finished([only("open", "show")])); #expect(model.pending?.id == "show")   // 对象回来后不落到默认动作
        #expect(model.back() && model.pending?.id == "open")
    }

    @Test func 换词_刷新_收起都取消旧查询() {
        let model = model()
        model.type("词"); #expect(a.tasks.map(\.isCancelled) == [true, false] && b.tasks.map(\.isCancelled) == [true, false])
        model.refresh(); #expect(a.tasks.map(\.isCancelled) == [true, true, false])
        model.close(); #expect((a.tasks + b.tasks).allSatisfy { $0.isCancelled })
    }
}

/// 真实面板加真实按键事件。
@MainActor @Suite(.serialized, .ownsScreen) struct 搜索面板 {
    let shell = RecordingShell()
    func make() -> SearchPanel {
        let center = Composition(shell: shell, defaults: .fresh, permissions: NoPermissions(), plugins: []).center
        return SearchPanel(center: center, sources: [CommandSource(center: center, shortcut: { _ in nil })])
    }
    func editor(_ panel: SearchPanel) throws -> NSTextView { try #require(panel.field.currentEditor() as? NSTextView) }
    func type(_ text: String, in panel: SearchPanel) throws { try editor(panel).insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }

    @Test func 只用键盘_唤起_筛选_执行退出() async throws {
        let panel = make(); defer { panel.dismiss() }
        panel.present()
        let editor = try editor(panel)
        #expect(panel.isKeyWindow && panel.firstResponder === editor)   // 唤起即可输入
        #expect(panel.field.accessibilityLabel() == "搜索命令")
        #expect(panel.model.rows.map(\.item.title) == ["打开设置", "插件中心", "退出 MacToolkit"])
        try type("tc", in: panel)
        #expect(panel.model.rows.map(\.item.title) == ["退出 MacToolkit"])            // 拼音首字母
        press(36, "\r", in: panel)
        #expect(!panel.isVisible)
        #expect(await eventually { shell.calls == ["quit"] })
    }

    @Test func 方向键移动_CmdK展开_Esc逐层返回() async throws {
        let panel = make(); defer { panel.dismiss() }
        panel.present()
        press(125, "\u{F701}", in: panel); press(125, "\u{F701}", in: panel); press(126, "\u{F700}", in: panel)
        #expect(panel.model.selected?.item.title == "插件中心")
        press(40, "k", .command, in: panel); #expect(panel.model.actionIndex == 0)
        press(53, "\u{1B}", in: panel); #expect(panel.isVisible && panel.model.actionIndex == nil)
        press(53, "\u{1B}", in: panel); #expect(!panel.isVisible)
        #expect(shell.calls.isEmpty)                                      // 收起不执行任何操作
        panel.present(); #expect(panel.field.stringValue.isEmpty && panel.model.selected?.item.title == "打开设置")
        press(40, "k", .command, in: panel); press(36, "\r", in: panel)
        #expect(await eventually { shell.calls == ["settings"] })
    }

    @Test func 打开期间可用性变化就重查_收起后不再查() {
        let center = Composition(shell: shell, defaults: .fresh, permissions: NoPermissions(), plugins: []).center, source = ManualSource("a")
        let panel = SearchPanel(center: center, sources: [source]); defer { panel.dismiss() }
        center.changes.send(); #expect(source.asked.isEmpty)
        panel.present(); #expect(source.asked.count == 1)
        center.changes.send(); #expect(source.asked.count == 2)
        panel.dismiss(); center.changes.send(); #expect(source.asked.count == 2)
    }

    @Test func 输入法组词时按键交给输入法() throws {
        let panel = make(); defer { panel.dismiss() }
        panel.present()
        let editor = try editor(panel)
        editor.setMarkedText("tui", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.hasMarkedText())
        for selector in [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.moveDown(_:))] {
            #expect(!panel.control(panel.field, textView: editor, doCommandBy: selector))
        }
        press(40, "k", .command, in: panel)
        #expect(panel.isVisible && panel.model.actionIndex == nil && shell.calls.isEmpty)
        editor.insertText("退出", replacementRange: editor.markedRange())
        #expect(panel.control(panel.field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
    }

    @Test func 零命中可清除_失去焦点即收起() throws {
        let panel = make(); defer { panel.dismiss() }
        panel.present()
        try type("不存在的命令", in: panel)
        #expect(panel.model.isEmptyResult && panel.model.pending == nil)
        press(36, "\r", in: panel); #expect(panel.isVisible)              // 没有可执行的对象，回车不做事
        panel.resignKey()
        #expect(!panel.isVisible && panel.model.phases.isEmpty)
        NSApp.mainMenu = MainMenu.make()
        panel.present(); press(13, "w", .command, in: panel)
        #expect(!panel.isVisible)
    }
}
