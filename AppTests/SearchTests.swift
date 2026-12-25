import AppKit
import CommandRouting
import Contracts
@testable import MacToolkit
import SwiftUI
import Testing

@MainActor @Suite struct 搜索规则 {
    let a = ManualSource("a"), b = ManualSource("b")
    func model() -> SearchModel { let model = SearchModel(center: CommandRouter.stub(), sources: [a, b]); model.open(); return model }
    func ids(_ model: SearchModel) -> [String] { model.rows.map { "\($0.id.source).\($0.id.item)" } }

    @Test func 只接受最新一次查询的结果() {
        let model = model()
        model.type("旧"); model.type("新")
        a.update[2](.finished([item("新")]))
        a.update[1](.finished([item("旧")]))                              // 乱序：旧查询后到
        a.update[0](.failed(.stale))
        #expect(ids(model) == ["a.新"] && model.query == "新" && model.strips.isEmpty)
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
        #expect(ids(model) == ["a.1", "b.2"] && model.strips.map(\.source.title) == ["b"] && !model.isLoading)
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
        func only(_ ids: String...) -> SearchResult {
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
        #expect(panel.field.accessibilityLabel() == "搜索" && panel.title == "搜索" && panel.field.placeholderAttributedString?.string == "命令")
        #expect(panel.model.rows.map(\.item.title) == ["设置…", "管理功能…", "首次设置…", "退出"])
        try type("tc", in: panel)
        #expect(panel.model.rows.map(\.item.title) == ["退出"])                       // 拼音首字母
        press(36, "\r", in: panel)
        #expect(!panel.isVisible)
        #expect(await eventually { shell.calls == ["quit"] })
    }

    @Test func 方向键移动_CmdK展开_Esc逐层返回() async throws {
        let panel = make(); defer { panel.dismiss() }
        panel.present()
        press(125, "\u{F701}", in: panel); press(125, "\u{F701}", in: panel); press(126, "\u{F700}", in: panel)
        #expect(panel.model.selected?.item.title == "管理功能…")
        let rows = panel.model.rows.map(\.id), selection = panel.model.selection
        press(40, "k", .command, in: panel); #expect(panel.model.actionIndex == 0)
        #expect(panel.model.rows.map(\.id) == rows && panel.model.selection == selection)   // 列表留在原处
        press(53, "\u{1B}", in: panel); #expect(panel.isVisible && panel.model.actionIndex == nil)
        press(53, "\u{1B}", in: panel); #expect(!panel.isVisible)
        #expect(shell.calls.isEmpty)                                      // 收起不执行任何操作
        panel.present(); #expect(panel.field.stringValue.isEmpty && panel.model.selected?.item.title == "设置…")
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
        panel.model.type(""); #expect(!panel.model.rows.isEmpty)           // 「清除输入」
        panel.closesOnResignKey = false; panel.resignKey(); #expect(panel.isVisible)
        panel.closesOnResignKey = true; panel.resignKey()
        #expect(!panel.isVisible && panel.model.phases.isEmpty)
        NSApp.mainMenu = MainMenu.make()
        panel.present(); press(13, "w", .command, in: panel)
        #expect(!panel.isVisible)
    }

    // MARK: 高度随内容变

    func open(_ sources: any SearchSource...) -> SearchPanel {
        let panel = SearchPanel(center: Composition(shell: shell, defaults: .fresh, permissions: NoPermissions(), plugins: []).center, sources: sources)
        panel.present()
        return panel
    }
    /// 输入行以下的高度。取整数，算式长了类型推断才不会把两边当成不同的类型。
    func height(_ panel: SearchPanel) -> Int { Int(panel.frame.height) - 60 }
    /// 单个动作，底栏因此是空的。
    func plain(_ id: String) -> SearchResult { var item = item(id); item.actions.removeLast(); return item }

    @Test func 结果从1条到11条再到0条_顶边不动_到上限就滚动() throws {
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        let top = panel.frame.maxY, left = panel.frame.minX
        #expect(panel.frame.height == 60)                                 // 第一批结果没到，只有输入行
        func check(_ count: Int, _ height: CGFloat, _ line: SourceLocation = #_sourceLocation) {
            source.update.last!(.finished((0..<count).map { plain("\($0)") }))
            #expect(panel.frame == CGRect(x: left, y: top - height, width: 680, height: height), sourceLocation: line)
        }
        check(1, 60 + 16 + 44); check(8, 60 + 368); check(11, 60 + 368)
        try type("无", in: panel); #expect(panel.frame.height == 428); check(0, 60 + 150)
        #expect(panel.model.isEmptyResult && !SearchLayout.hasFooter(panel.model))
        check(2, 60 + 16 + 88)
        try type("词", in: panel)
        #expect(panel.model.rows.isEmpty && panel.frame.height == 164)    // 换词后先保持原高
        check(3, 60 + 16 + 132)
    }

    @Test func 双行更高_预览由条目声明_命令有输入时也没有() throws {
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        var file = plain("1"); file.subtitle = "工作目录"
        source.update[0](.finished([plain("0"), file])); #expect(height(panel) == 16 + 44 + 50)
        let commands = make(); defer { commands.dismiss() }
        commands.present(); try type("设置", in: commands)
        let item = try #require(commands.model.selected?.item)
        #expect(item.preview == nil && item.subtitle == nil && item.accessories.isEmpty && !item.isDimmed && item.unavailable == nil)
        #expect(commands.model.selected?.isAmbiguous == false && commands.model.selected?.spokenDetail == "来源 Popdo，也叫 设置、打开设置、偏好设置")
    }

    @Test func 动作多于一个才有底栏_CmdK展开后列表与选中行不变() {
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        source.update[0](.finished([plain("1"), item("2")]))
        #expect(!panel.model.hasMoreActions && height(panel) == 16 + 88)
        panel.model.move(1); #expect(panel.model.hasMoreActions && height(panel) == 16 + 88 + 38)
        let rows = panel.model.rows.map(\.id), selection = panel.model.selection, top = panel.frame.maxY
        press(40, "k", .command, in: panel)
        #expect(panel.model.isActionsOpen && panel.model.rows.map(\.id) == rows && panel.model.selection == selection && panel.frame.maxY == top)
        #expect(height(panel) == 8 + 44 + 13 + 68 + 8 + 38)     // 浮层放得下
        panel.model.select(rows[1]); #expect(!panel.model.isActionsOpen && panel.model.selection == rows[1])   // 点列表即收起
        press(40, "k", .command, in: panel); panel.model.select(rows[0])
        #expect(!panel.model.isActionsOpen && panel.model.selection == rows[0] && height(panel) == 16 + 88)
    }

    @Test func 重查时底栏一出现就改高_当场回来的不闪() throws {
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        let top = panel.frame.maxY
        source.update[0](.finished([plain("1")])); #expect(height(panel) == 60)
        panel.model.refresh()                                             // 结果留着，底栏写「正在查」
        #expect(panel.model.status == "正在查a" && height(panel) == 60 + 38 && panel.frame.height == SearchLayout.height(of: panel.model) && panel.frame.maxY == top)
        source.update[1](.finished([plain("1")])); #expect(height(panel) == 60)

        let commands = make(); defer { commands.dismiss() }
        commands.present()
        let fit = commands.model.onChange, before = commands.frame.height
        var heights: Set<CGFloat> = []
        commands.model.onChange = { fit(); heights.insert(commands.frame.height) }
        commands.model.refresh(); #expect(heights == [before])
    }

    @Test func 动作失效后重新选一个_底栏消失就改高() {
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        let reselect: [() -> Void] = [{ press(125, "\u{F701}", in: panel) }, { panel.model.selectAction("open") }]
        for select in reselect {
            source.update.last!(.finished([item("1")]))
            panel.model.toggleActions(); panel.model.move(1); panel.model.refresh()
            source.update.last!(.finished([plain("1")]))                  // 选中的那个动作没有了
            #expect(panel.model.unavailable != nil && height(panel) == 8 + 44 + 13 + 40 + 8 + 38)
            select()
            #expect(panel.model.pending != nil && panel.model.status == nil && height(panel) == 8 + 44 + 13 + 40 + 8)
            #expect(panel.frame.height == SearchLayout.height(of: panel.model))
            _ = panel.model.back(); panel.model.refresh()
        }
    }

    @Test func 来源失败的提示条在末尾_重试只重查它_其他结果保留() {
        let a = ManualSource("a"), b = ManualSource("b"), panel = open(a, b); defer { panel.dismiss() }
        #expect(panel.field.placeholderAttributedString?.string == "a、b")
        a.update[0](.finished([plain("1")])); #expect(panel.model.status == "正在查b" && height(panel) == 60 + 38)
        b.update[0](.failed(.failed(.internalError, "磁盘未连接")))
        #expect(panel.model.strips.map(\.source.id) == ["b"] && panel.model.status == nil && height(panel) == 60 + 48)
        panel.model.retry("b")
        #expect(a.asked.count == 1 && b.asked.count == 2 && panel.model.strips.isEmpty && panel.model.rows.count == 1)
        b.update[1](.finished([plain("1")]))
        #expect(panel.model.rows.map(\.isAmbiguous) == [true, true] && height(panel) == 16 + 88)     // 重名才写来源
    }

    @Test func 不能执行的条目可以选中_底栏说明原因_未开启的回车去开启() async {
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        var gone = plain("1"), off = plain("2"), opened = 0
        gone.actions = []; gone.unavailable = "应用已移走"
        off.isDimmed = true; off.accessories = [.button("去开启")]; off.actions = [.init(id: "enable", title: "去开启", symbol: "switch.2") { opened += 1 }]
        source.update[0](.finished([gone, off]))
        #expect(panel.model.selected?.id.item == "1" && panel.model.pending == nil && panel.model.status == "应用已移走")
        press(36, "\r", in: panel); #expect(panel.isVisible)
        press(125, "\u{F701}", in: panel); #expect(panel.model.status == nil && panel.model.selected?.spokenDetail == "来源 测试，去开启")
        press(36, "\r", in: panel); #expect(!panel.isVisible)
        #expect(await eventually { opened == 1 })
    }

    @Test func 没有来源时占位是搜索_只有输入行() {
        let panel = open(); defer { panel.dismiss() }
        #expect(panel.field.placeholderAttributedString?.string == "搜索" && panel.frame.height == 60 && !panel.model.isEmptyResult)
    }

    @Test func QuickLook不抢键盘_随选中行换_随面板收起() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: folder) }
        let files = try ["1", "2"].map { name in let file = folder.appending(path: "\(name).txt"); try Data(name.utf8).write(to: file); return file }
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        source.update[0](.finished(files.map { var row = item($0.lastPathComponent); row.quickLook = $0; return row }))
        func shown() -> [String] { NSApp.windows.filter { $0 is QuickLookPanel && $0.isVisible }.map(\.title) }
        press(16, "y", .command, in: panel); #expect(shown() == ["1.txt"] && panel.isKeyWindow && panel.isVisible)
        press(125, "\u{F701}", in: panel); #expect(shown() == ["2.txt"])
        press(49, " ", in: panel); #expect(shown().isEmpty && panel.isVisible && panel.field.stringValue.isEmpty)
        press(16, "y", .command, in: panel); panel.dismiss(); #expect(shown().isEmpty)
    }

    @Test func 改高时不打断输入法() throws {
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        let editor = try editor(panel)
        editor.setMarkedText("tui", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        for count in [5, 0, 1] {
            source.update.last!(.finished((0..<count).map { item("\($0)") })); panel.contentView?.layoutSubtreeIfNeeded()
            #expect(panel.firstResponder === editor && editor.hasMarkedText() && editor.string == "tui")
        }
    }

    @Test func 超过8行时选中行总看得见() async throws {
        func find(_ view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(find).first }
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        try await Task.sleep(for: .milliseconds(100))                     // 结果晚到：那时面板只有输入行高
        func shown(_ rows: ClosedRange<CGFloat>) async throws {
            try await Task.sleep(for: .milliseconds(200))
            let visible = try #require(panel.contentView.flatMap(find)).contentView.documentVisibleRect
            #expect(visible.minY <= rows.lowerBound * 44 && visible.maxY >= rows.upperBound * 44, "\(visible)")
        }
        source.update[0](.finished((0..<11).map { item("\($0)") })); try await shown(0...8)
        panel.model.select(panel.model.rows[10].id); try await shown(3...11)
        panel.model.select(panel.model.rows[0].id); try await shown(0...8)
        panel.model.type("词"); source.update[1](.finished([item("0")])); try await shown(0...1)
        panel.model.type(""); source.update[2](.finished((0..<11).map { item("\($0)") })); try await shown(0...8)
    }

    /// 真实鼠标事件，坐标从面板左上角算起。
    func click(_ x: CGFloat, _ y: CGFloat, in panel: SearchPanel) async {
        panel.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(100))                    // SwiftUI 下一轮才换上新内容的点击区域
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: panel.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
    }

    @Test func 鼠标点重试_点列表收起动作层_点清除输入_输入框不丢键盘() async throws {
        let source = ManualSource("a"), panel = open(source); defer { panel.dismiss() }
        let editor = try editor(panel)
        source.update[0](.partial([item("1"), item("2")])); source.update[0](.failed(.stale))
        await click(630, 60 + 8 + 88 + 4 + 22, in: panel)
        #expect(await eventually { source.asked.count == 2 })
        source.update[1](.finished([item("1"), item("2")]))
        panel.model.toggleActions(); await click(100, 60 + 8 + 44 + 22, in: panel)
        #expect(await eventually { !panel.model.isActionsOpen && panel.model.selection?.item == "2" })
        try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))  // 否则被当成双击的第二下
        panel.model.toggleActions(); await click(100, 60 + 8 + 88 + 15, in: panel)     // 列表下方的空白
        #expect(await eventually { !panel.model.isActionsOpen } && panel.model.selection?.item == "2")
        try type("无", in: panel); source.update[2](.finished([]))
        await click(340, 60 + 92, in: panel)
        #expect(await eventually { source.asked.last == "" } && panel.field.stringValue.isEmpty && panel.firstResponder === editor && panel.isKeyWindow)
    }
}
