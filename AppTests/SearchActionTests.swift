import AppKit
import CommandRouting
import Contracts
@testable import Popdo
import SwiftUI
import Testing

/// 手动放行的一步：复核、展开、改动都用它停在半路。
@MainActor private final class Gate {
    private(set) var asked = 0
    var isOpen = false
    func pass() async { asked += 1; while !isOpen { try? await Task.sleep(for: .milliseconds(1)) } }
    /// 取消了就抛 `.cancelled`，与真的复制一样。
    func work() async throws(ActionError) {
        asked += 1
        while !isOpen { if Task.isCancelled { throw .cancelled }; try? await Task.sleep(for: .milliseconds(1)) }
    }
}
@MainActor private final class Told: Notices {
    var shown: [(notice: Notice, press: (@MainActor () -> Void)?)] = []
    func show(_ notice: Notice, onButton: (@MainActor () -> Void)?) { shown.append((notice, onButton)) }
    func dismiss(key: String) {}
}

/// 动手之前与之后：复核、确认、撤销、打开别的窗口、拖出。面板造出来、打开，但不上屏。
@MainActor @Suite(.serialized) final class 搜索面板的动作 {
    private final class Log { var ran: [String] = [], said: [String] = [], alerts: [String] = [], raised = 0, beeps = 0, watching = 0, isHere = false, front: ((Bool) -> Void)? }
    private let source = ManualSource("a", understandsTokens: true, categories: [.files, .folders]), log = Log(), gate = Gate(), told = Told(), panel: SearchPanel
    private var model: SearchModel { panel.model }
    private var reason: String?
    init() {
        panel = SearchPanel(center: CommandRouter.stub(), sources: [source], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), mouse: FakeMouse(), target: { nil }, notices: told,
                            ask: { [log] in log.alerts.append($0.messageText); return .cancel })
        panel.say = { [log] in log.said.append($0) }; panel.beep = { [log] in log.beeps += 1 }; panel.regain = { [log] in log.raised += 1 }
        panel.watchFront = { [log] body in log.watching += 1; log.front = body; return Subscription { log.watching -= 1 } }; panel.isHere = { [log] in log.isHere }
        panel.pause = .seconds(60)
        panel.layoutIfNeeded(); panel.begin(); panel.makeFirstResponder(panel.field)
        try! #require(panel.field.currentEditor() as? NSTextView).insertText("报价", replacementRange: NSRange(location: NSNotFound, length: 0))
    }
    isolated deinit { panel.dismiss() }

    private func act(_ id: String, _ title: String? = nil, key: KeyCombo? = nil, staysOpen: Bool = false, isDestructive: Bool = false, confirmation: String? = nil, opensWindow: Bool = false, progress: String? = nil, as effect: SearchResult.Action.Effect? = nil) -> SearchResult.Action {
        .init(id: id, title: title ?? id, symbol: "doc", key: key, staysOpen: staysOpen, isDestructive: isDestructive, confirmation: confirmation, opensWindow: opensWindow, effect: effect ?? .run { [log] in log.ran.append(id) }, progressTitle: progress)
    }
    /// 一行文件。要复核的，放行之后才答复。
    private func row(_ id: String = "1", verified: Bool = false, _ actions: SearchResult.Action...) -> SearchResult {
        var row = item(id); row.category = .files
        row.actions = actions.isEmpty ? [act("打开")] : actions
        row.quickLook = URL(filePath: "/不存在/\(id).pdf"); row.dragFile = row.quickLook; row.preview = .init(file: row.quickLook)
        if verified { row.verify = { [gate, weak self] in await gate.pass(); return self?.reason } }
        return row
    }
    private func fill(_ rows: SearchResult...) { source.update.last!(.finished(rows)) }
    private func enter() { press(#selector(NSResponder.insertNewline(_:))) }
    private func escape() { press(#selector(NSResponder.cancelOperation(_:))) }
    /// 有输入框的交给它，确认那一页由面板自己接。
    private func press(_ selector: Selector) {
        if let editor = panel.firstResponder as? NSTextView { _ = panel.control(model.isActionsOpen ? panel.layerField : panel.field, textView: editor, doCommandBy: selector) } else {
            panel.keyDown(with: key(selector == #selector(NSResponder.insertNewline(_:)) ? 36 : 53))
        }
    }
    private func key(_ code: UInt16, repeats: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: repeats, keyCode: code)!
    }
    private func shown() -> Offstage { Offstage(SearchView(model: model, field: NSTextField(), perform: { [panel] in panel.perform($0) }) {} run: { _ in }, width: SearchLayout.width, height: SearchLayout.height(of: model)) }
    private func rest() async { try? await Task.sleep(for: .milliseconds(20)) }

    @Test func 动作层的标题只去掉末尾的省略号() {
        for (title, shown) in [("强制退出…", "强制退出"), ("用「a…b」打开…", "用「a…b」打开"), ("Quit...", "Quit"), ("预览", "预览")] {
            model.ask(title, "要继续吗？") {}
            #expect(model.page?.title == shown && log.said.last == "\(shown)，要继续吗？")
        }
    }

    // MARK: 复核

    @Test func 复核通过才执行并收起_等着时再按回车不算() async {
        fill(row(verified: true)); enter(); enter(); enter()
        #expect(await eventually { gate.asked == 1 } && panel.isOpen && log.ran.isEmpty && log.beeps == 0)
        gate.isOpen = true; #expect(await eventually { log.ran == ["打开"] } && !panel.isOpen && gate.asked == 1)
    }
    @Test func 不通过就留在面板里_变灰写原因_换批后还在_换词才清() async {
        reason = "文件不在原处了"; gate.isOpen = true
        fill(row(verified: true), row("2")); enter()
        #expect(await eventually { model.selected?.unavailable == "文件不在原处了" })
        #expect(panel.isOpen && log.ran.isEmpty && model.query == "报价" && panel.field.stringValue == "报价" && model.status == "文件不在原处了" && log.said == ["文件不在原处了"])
        #expect(model.selected?.item.preview == nil && model.selected?.item.quickLook == nil && !model.hasMoreActions)
        fill(row("0"), row(verified: true), row("2")); #expect(model.rows.first { $0.id.item == "1" }?.unavailable == "文件不在原处了" && model.selection?.item == "1")
        enter(); await rest(); #expect(log.ran.isEmpty)
        model.type("报价单"); fill(row(verified: true)); #expect(model.selected?.unavailable == nil)
    }
    @Test func Esc_换词_移动_换类别_收起_都让等着的作废() async {
        let ways: [(String, () -> Void)] = [("Esc", { self.escape() }), ("换词", { self.model.type("报价单") }), ("移动", { self.model.move(1) }), ("换模式", { self.model.choose(.files) }), ("动作层", { self.model.toggleActions(); self.model.toggleActions() }), ("收起", { self.panel.dismiss() })]
        for (index, way) in ways.enumerated() {
            if model.mode != .all { model.choose(.all) }
            model.type("词\(index)"); fill(row(verified: true), row("2", verified: true)); enter()
            #expect(await eventually { gate.asked == index + 1 }, "\(way.0)"); way.1(); #expect(panel.isOpen == (way.0 != "收起"), "\(way.0)")
        }
        gate.isOpen = true; await rest(); #expect(log.ran.isEmpty && model.rows.allSatisfy { $0.unavailable == nil })
    }
    /// 文件来源分几路查，撤销后重查时系统搜索先答完、还没有这一行，索引随后才答。
    @Test func 重查还没答完时按键照样算_不落到别的行_真没了才停() async {
        let next = act("打开方式", as: .submenu { [self.act("阅卷"), self.act("纸上谈")] }), own = row(verified: true, next)
        func ask(_ isFinal: Bool = false) { model.refresh(); source.update.last!(SearchBatch(items: [row("2")], isFinal: isFinal)) }
        fill(own, row("2")); enter(); #expect(await eventually { gate.asked == 1 })
        ask(); #expect(model.selection?.item == "1" && model.selected?.unavailable == nil && model.isLoading)
        gate.isOpen = true; #expect(await eventually { model.page?.title == "打开方式" })   // 按下以后才答了一半的
        ask(); model.move(1); enter(); #expect(await eventually { log.ran == ["纸上谈"] } && log.beeps == 0)   // 答了一半以后才按的
        // 换掉了的由复核拦下；答完仍没有它就是失效，都不落到剩下的那一行。
        for (reason, isFinal) in [("文件不在原处了", false), (nil, true)] as [(String?, Bool)] {
            if !panel.isOpen { panel.begin() }
            self.reason = reason; model.type("词\(isFinal)"); fill(own, row("2")); ask(isFinal); enter()
            #expect(await eventually { model.selected?.unavailable == reason ?? "已失效，请重新选择" } && model.selection?.item == "1")
            await rest(); #expect(log.ran == ["纸上谈"] && !model.isActionsOpen && panel.isOpen)
        }
    }
    @Test func 超过200毫秒才转圈() async {
        fill(row(verified: true)); enter(); await rest(); #expect(!model.isSlow)
        #expect(await eventually { model.isSlow } && shown().labeled("正在确认") != nil)
        gate.isOpen = true; #expect(await eventually { !model.isSlow && log.ran == ["打开"] })
    }
    @Test func 预览也先复核_不通过不看() async {
        fill(row(verified: true)); model.togglePreview(); #expect(await eventually { gate.asked == 1 } && model.quickLook == nil)
        gate.isOpen = true; #expect(await eventually { model.quickLook != nil }); model.togglePreview(); #expect(model.quickLook == nil)
        reason = "文件不在原处了"; model.togglePreview(); #expect(await eventually { model.selected?.unavailable != nil } && model.quickLook == nil)
    }
    @Test func 等着预览时按回车_照样执行() async {
        fill(row(verified: true)); model.togglePreview(); #expect(await eventually { gate.asked == 1 }); enter(); #expect(await eventually { gate.asked == 2 })
        gate.isOpen = true; #expect(await eventually { log.ran == ["打开"] })
    }
    @Test func 还在云端的预览前说明会下载_换到它也不自动看() async {
        var remote = row("云"); remote.isRemote = true
        fill(row(), remote); model.togglePreview(); #expect(model.quickLook != nil); model.move(1); #expect(model.quickLook == nil)
        model.togglePreview(); #expect(model.quickLook == nil && model.page?.title == "预览" && shown().texts.contains("文件还在云端，预览会先下载。"))
        escape(); #expect(!model.isActionsOpen && model.quickLook == nil)
        model.togglePreview(); enter(); #expect(model.quickLook?.lastPathComponent == "云.pdf" && !model.isActionsOpen)
    }
    @Test func 还在云端的不取缩略图_行尾画云朵也念出来() async {
        var asked = 0
        let images = SearchImages(icon: { _ in nil }, preview: { _ in asked += 1; return nil }), model = SearchModel(center: CommandRouter.stub(), sources: [source], images: images)
        model.open(); model.type("报价")
        func show(_ row: SearchResult) async -> Offstage {
            source.update.last!(.finished([row]))
            let view = Offstage(SearchView(model: model, field: NSTextField()) {} run: { _ in }, width: SearchLayout.width, height: SearchLayout.height(of: model)); await rest(); return view
        }
        var remote = row(); remote.isRemote = true
        #expect((await show(remote).labeled("标题1")?.value as? String)?.contains("还在云端") == true && asked == 0)
        _ = await show(row()); #expect(asked == 1)
    }

    // MARK: 改动与撤销

    @Test func 做完面板不收_写结果与撤销_那一行是已处理_下次输入时撤下() async {
        let undone = Log()
        fill(row("1", act("移到废纸篓", as: .change { SearchOutcome(text: "已移到废纸篓") { undone.ran.append("放回") } })), row("2")); enter()
        #expect(await eventually { model.status == "已移到废纸篓" } && panel.isOpen && model.statusButton == .undo && log.said.last == "已移到废纸篓")
        #expect(model.selected?.isDone == true && model.selected?.item.accessories == [.tag("已处理")] && model.pending == nil && !model.hasMoreActions)
        fill(row("2")); #expect(model.selected?.id.item == "1" && model.selected?.isDone == true && model.status == "已移到废纸篓")   // 来源撤下它了，也不写成不在原处
        let view = shown(); #expect(view.labeled("撤销") != nil && !view.texts.contains("更多动作"))
        view.labeled("撤销")?.press(); #expect(await eventually { undone.ran == ["放回"] && !model.isWorking } && model.statusButton == nil && model.status != "已移到废纸篓")
        fill(row("1"), row("2")); #expect(model.selected?.id.item == "1" && model.selected?.unavailable == nil && model.selected?.item.accessories.isEmpty == true && model.selected?.item.dragFile != nil)
        fill(row("1", act("移到废纸篓", as: .change { SearchOutcome(text: "已移到废纸篓") {} }))); enter(); #expect(await eventually { model.statusButton == .undo })
        model.type("报价单"); #expect(model.statusButton == nil && model.status != "已移到废纸篓")
    }
    @Test func 没做成写在底栏_不弹窗_放不回去说明在哪() async {
        fill(row("1", act("改名", as: .change { () throws(ActionError) in throw .failed(.file, "已有同名文件") }))); enter()
        #expect(await eventually { model.status == "没有完成：已有同名文件" } && model.selected?.unavailable == nil && model.statusButton == nil)
        fill(row("1", act("移走", as: .change { SearchOutcome(text: "已移走") { () throws(ActionError) in throw .failed(.file, "放不回去，它还在废纸篓") } }))); enter()
        #expect(await eventually { model.statusButton == .undo }); model.undo()
        #expect(await eventually { model.status == "放不回去，它还在废纸篓" } && model.statusButton == nil && model.selected?.isDone == true && log.alerts.isEmpty && panel.isOpen)
    }
    @Test func 正在做的时候Esc是取消_不收面板_再按才照常退() async {
        fill(row("1", act("copy", "复制到…", progress: "正在复制", as: .change { [gate] () throws(ActionError) in try await gate.work(); return SearchOutcome(text: "已复制") }))); enter()
        #expect(await eventually { model.status == "正在复制" } && model.statusButton == .cancel && shown().labeled("取消") != nil)
        enter(); #expect(log.beeps == 1)                                                    // 一次只做一件
        escape(); #expect(await eventually { !model.isWorking } && panel.isOpen && model.status == nil && model.selected?.unavailable == nil && told.shown.isEmpty)
        escape(); #expect(!panel.isOpen)
    }
    /// 标题会换字、会译成别的语言，底栏那句不能从它拼出来。
    @Test(arguments: ["移动到…", "Move to…", "换了说法"]) func 底栏正在做什么由动作给整句_与标题无关_没给的写正在处理(_ title: String) async {
        let body: SearchResult.Action.Effect = .change { [gate] () throws(ActionError) in try await gate.work(); return SearchOutcome(text: "已移动") {} }
        let edit: SearchResult.Action.Effect = .edit(SearchEdit(text: "甲") { [gate] _ throws(ActionError) in try await gate.work(); return SearchOutcome(text: "已改名") })
        for (progress, shows) in [("正在移动", "正在移动"), (nil, "正在处理")] as [(String?, String)] {
            for effect in [body, edit] {
                gate.isOpen = false; fill(row("1", act("move", title, progress: progress, as: effect))); enter()
                if model.isActionsOpen { model.write("乙"); enter() }
                #expect(await eventually { model.status == shows } && model.statusButton == .cancel)
                shown().labeled("取消")?.press(); #expect(await eventually { !model.isWorking } && model.status == nil)
            }
            fill(row("1", act("move", title, progress: progress, as: body))); gate.isOpen = true; enter()
            #expect(await eventually { model.status == "已移动" } && model.statusButton == .undo); shown().labeled("撤销")?.press()
            #expect(await eventually { !model.isWorking && model.selected?.isDone == false } && model.statusButton == nil)   // 撤销后重查，底栏写「正在查」
        }
    }
    @Test func 做到一半收起_照常做完_结果用通知说_也能撤销() async {
        let undone = Log()
        fill(row("1", act("移动", as: .change { [gate] () throws(ActionError) in try await gate.work(); return SearchOutcome(text: "已移动到「归档」") { undone.ran.append("放回") } }))); enter()
        #expect(await eventually { gate.asked == 1 }); panel.dismiss(); panel.begin(); gate.isOpen = true
        #expect(await eventually { told.shown.count == 1 } && told.shown[0].notice.title == "已移动到「归档」" && told.shown[0].notice.button == "撤销" && model.statusButton == nil)   // 又打开的那次不写
        told.shown[0].press?(); #expect(await eventually { undone.ran == ["放回"] })
        model.type("词"); fill(row("1", act("移动", as: .change { () throws(ActionError) in throw .failed(.file, "磁盘满了") }))); enter(); panel.dismiss()
        #expect(await eventually { told.shown.count == 2 } && told.shown[1].notice.title == "没有完成：磁盘满了" && told.shown[1].notice.tone == .warning && log.alerts.isEmpty)
    }

    @Test func 在通知里撤销没做成_都说原因_自己取消与交代过的不说() async {
        let errors: [(ActionError, String?)] = [(.disabled("files"), "「files」未开启"), (.stale, "内容或目标变了"), (.busy(nil, nil), "正在忙，稍后再试"), (.failed(.file, "放不回去，它还在废纸篓"), "放不回去，它还在废纸篓"), (.cancelled, nil), (.failed(.told, "说过了"), nil)]
        for (index, (error, text)) in errors.enumerated() {
            if !panel.isOpen { panel.begin() }
            told.shown = []; model.type("词\(index)"); fill(row("1", act("移走", as: .change { SearchOutcome(text: "已移走") { () throws(ActionError) in throw error } }))); enter(); panel.dismiss()
            #expect(await eventually { told.shown.count == 1 }); told.shown[0].press?(); await rest()
            #expect(told.shown.dropFirst().map(\.notice.title) == [text].compactMap(\.self) && told.shown.dropFirst().allSatisfy { $0.notice.tone == .warning }, "\(error)")
        }
    }

    // MARK: 从外面交来的一个文件（规格 context-menu 第 5 节）

    private let file = SearchToken(id: "f", source: "a", title: "登录报错.png", symbol: "doc", value: "only:/登录报错.png")
    /// 面板关着时交来，那一行也到了。
    private func hand(_ rows: SearchResult...) { panel.dismiss(); panel.present(on: file); source.update.last!(.finished(rows)) }
    private func write(_ text: String) throws { try #require(panel.firstResponder as? NSTextView).insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }

    @Test func 交来的那一行一到就展开动作_为它打开的面板按一次Esc就收起() {
        panel.dismiss(); let raised = log.raised; panel.present(on: file)
        #expect(panel.isOpen && log.raised == raised + 1 && model.tokens == [file] && !model.isActionsOpen && !model.showsModes && panel.firstResponder === panel.field.currentEditor())
        source.update.last!(.partial([])); #expect(!model.isActionsOpen)   // 还没到
        fill(row("1", act("打开"), act("提取文字")))
        #expect(model.isActionsOpen && model.pending?.id == "打开" && panel.firstResponder === panel.layerField.currentEditor())
        escape(); #expect(!panel.isOpen)
    }
    @Test func 原来就开着的_先收动作列表_再按回到原来的词_标签_模式_选中的行() {
        let place = SearchToken(id: "p", source: "a", title: "合同", symbol: "folder", value: "at:/合同", trail: [])
        fill(row("1"), row("2")); model.move(1); model.toggleActions()
        panel.present(on: file); #expect(model.query == "" && panel.field.stringValue == "" && model.mode == .folders && !model.isActionsOpen)
        fill(row("f")); #expect(model.isActionsOpen); escape(); #expect(panel.isOpen && !model.isActionsOpen && model.tokens == [file])
        escape(); #expect(panel.isOpen && model.query == "报价" && panel.field.stringValue == "报价" && model.tokens.isEmpty && model.mode == .all)
        fill(row("1"), row("2")); #expect(model.selection?.item == "2" && !model.isActionsOpen)
        // 在文件夹里时交来两个：一次退回那个文件夹，再退才是进去之前。
        model.rewrite("", [place]); fill(row("里面"))
        panel.present(on: file); fill(row("f")); panel.present(on: SearchToken(id: "g", source: "a", title: "说明.txt", symbol: "doc", value: "only:/说明.txt")); fill(row("g")); #expect(model.isActionsOpen && model.tokens.map(\.title) == ["说明.txt"])
        escape(); escape(); #expect(panel.isOpen && model.place == place)
        escape(); #expect(panel.isOpen && model.place == nil && model.query == "报价"); escape(); #expect(!panel.isOpen)
    }
    @Test func 动作列表里打了字_在打开方式_改名里_正看着预览_Esc先退那一层() async throws {
        let more = act("打开方式", as: .submenu { [self.act("阅卷")] }), rename = act("改名", as: .edit(SearchEdit(text: "旧") { _ in SearchOutcome(text: "") }))
        hand(row("1", act("打开"), more, rename)); try write("打开"); #expect(model.isFiltering)
        escape(); #expect(panel.isOpen && !model.isActionsOpen); escape(); #expect(!panel.isOpen)   // 没有原来的搜索可回

        hand(row("1", act("打开"), more, rename)); model.selectAction("打开方式"); enter(); #expect(await eventually { model.page?.title == "打开方式" })
        escape(); #expect(panel.isOpen && model.pending?.id == "打开方式")
        model.selectAction("改名"); enter(); #expect(await eventually { model.page?.title == "改名" }); escape(); #expect(panel.isOpen && model.pending?.id == "改名")
        #expect(model.togglePreview() && model.quickLook != nil); escape(); #expect(panel.isOpen && model.quickLook == nil && model.isActionsOpen)
        escape(); #expect(!panel.isOpen)
    }
    @Test func 动作列表只自己展开一次_重查_复核_做完回来都不再弹() async {
        hand(row("1", verified: true, act("钉住", staysOpen: true))); #expect(model.isActionsOpen)
        model.toggleActions(); #expect(!model.isActionsOpen)
        fill(row("1", act("钉住", staysOpen: true))); model.refresh(); #expect(!model.isActionsOpen)
        fill(row("1", verified: true, act("钉住", staysOpen: true))); gate.isOpen = true
        model.toggleActions(); enter(); #expect(await eventually { log.ran == ["钉住"] }); await rest(); fill(row("1")); #expect(panel.isOpen && !model.isActionsOpen)
        // 又交来一次才再展开；整行不能用的没有动作可展开，之后好了也不弹。
        panel.present(on: file); var lost = row("1"); lost.actions = []; lost.unavailable = "文件不在原处了"
        fill(lost); #expect(!model.isActionsOpen && model.status == "文件不在原处了"); fill(row("1")); #expect(!model.isActionsOpen)
        panel.present(on: file); fill(row("1")); #expect(model.isActionsOpen)
    }
    @Test(arguments: ["按键", "带⌘的键", "打字", "按着不放"]) func 那一行还没到用户就动了手_不再弹(_ way: String) throws {
        panel.dismiss(); panel.present(on: file)
        switch way {
        case "按键": panel.sendEvent(key(126))
        case "带⌘的键": _ = panel.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: "2", charactersIgnoringModifiers: "2", isARepeat: false, keyCode: 19)!)
        case "打字": try write("报")
        default: panel.sendEvent(key(126, repeats: true))   // 叫出面板的快捷键还没松开
        }
        fill(row("1")); #expect(model.isActionsOpen == (way == "按着不放") && model.tokens.isEmpty == (way == "打字"))
    }
    @Test func 收起动作列表后打字_标签去掉_就是普通搜索() throws {
        hand(row("1")); model.toggleActions(); #expect(panel.firstResponder === panel.field.currentEditor())
        try write("合同"); #expect(model.tokens.isEmpty && model.query == "合同" && source.requests.last?.tokens.isEmpty == true && source.requests.last?.text == "合同" && panel.field.stringValue == "合同")
        fill(row("1")); #expect(!model.isActionsOpen); escape(); #expect(!panel.isOpen)
        // 写的是条件也一样；点标签上的 × 与清空相同。
        hand(row("1")); model.toggleActions(); model.remove(file); #expect(model.tokens.isEmpty && panel.isOpen && !model.leave())
    }

    // MARK: 层里的几页

    @Test func 打字筛选动作_搜索词不变_筛没了按回车不执行() throws {
        fill(row("1", act("打开"), act("复制文件"), act("复制路径"), act("移到废纸篓"))); model.toggleActions()
        #expect(panel.firstResponder === panel.layerField.currentEditor() && !shown().texts.contains("没有结果"))
        let editor = try #require(panel.layerField.currentEditor() as? NSTextView), old = SearchLayout.content(of: model)
        editor.insertText("fz", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(model.actions.map(\.id) == ["复制文件", "复制路径"] && model.actionIndex == 0 && model.query == "报价" && panel.field.stringValue == "报价" && SearchLayout.content(of: model) == old)
        model.move(1); #expect(model.pending?.id == "复制路径")
        editor.insertText("没有", replacementRange: NSRange(location: NSNotFound, length: 0)); #expect(model.actions.isEmpty && shown().texts.contains("没有结果") && model.pending == nil); enter(); #expect(log.beeps == 1)
        model.closeActions(); #expect(panel.firstResponder === panel.field.currentEditor() && panel.field.currentEditor()?.selectedRange == NSRange(location: 2, length: 0))
    }
    @Test func 下一层展开时才取_Esc与返回退回上一层_在里面执行() async {
        let load = act("打开方式", as: .submenu { [gate] in await gate.pass(); return [self.act("阅卷"), self.act("选其他应用…")] })
        fill(row("1", act("打开"), load)); model.toggleActions(); model.move(1); #expect(gate.asked == 0); enter()
        #expect(await eventually { gate.asked == 1 }); gate.isOpen = true
        #expect(await eventually { model.page?.title == "打开方式" } && model.actions.map(\.id) == ["阅卷", "选其他应用…"] && model.actionIndex == 0)
        escape(); #expect(model.page?.title == "" && model.pending?.id == "打开方式"); enter(); #expect(await eventually { model.page?.title == "打开方式" })
        shown().labeled("返回")?.press(); #expect(model.pending?.id == "打开方式"); enter(); #expect(await eventually { model.page?.title == "打开方式" })
        enter(); #expect(await eventually { log.ran == ["阅卷"] } && !panel.isOpen)
    }
    @Test func 改名_先选中后缀前_同名写在下面不能提交_换后缀再问一次() async throws {
        let name = "报价单-定稿.pdf", log = log
        let edit = SearchEdit(text: name, selection: name.startIndex..<name.firstIndex(of: ".")!) { $0 == "二期.pdf" ? "已有同名文件" : nil } confirm: { $0.hasSuffix(".pdf") ? nil : "后缀从 .pdf 改成 .txt？" } commit: { log.ran.append($0); return SearchOutcome(text: "已改名") }
        fill(row("1", act("打开"), act("改名", "改名…", as: .edit(edit)))); model.toggleActions(); model.move(1); enter()
        #expect(model.page?.title == "改名" && panel.layerField.stringValue == name)
        let editor = try #require(panel.layerField.currentEditor() as? NSTextView); #expect(editor.selectedRange() == NSRange(location: 0, length: 6))
        #expect(SearchLayout.layer(of: model) == 116)
        editor.insertText("二期", replacementRange: NSRange(location: NSNotFound, length: 0)); enter()
        #expect(await eventually { model.page?.problem == "已有同名文件" } && log.said.last == "已有同名文件" && SearchLayout.layer(of: model) == 139)
        #expect(shown().elements.first { $0.label == "改名" && $0.role == "AXButton" }?.isEnabled == false); enter(); #expect(log.beeps == 1 && log.ran.isEmpty)
        editor.selectAll(nil); editor.insertText("二期.txt", replacementRange: NSRange(location: NSNotFound, length: 0)); #expect(model.page?.problem == nil); enter()
        #expect(await eventually { shown().texts.contains("后缀从 .pdf 改成 .txt？") } && log.said.last == "改名，后缀从 .pdf 改成 .txt？" && SearchLayout.layer(of: model) == 106 && log.ran.isEmpty)
        escape(); #expect(panel.layerField.stringValue == "二期.txt" && model.query == "报价"); enter(); #expect(await eventually { if case .ask? = model.page?.content { true } else { false } })
        panel.keyDown(with: key(36, repeats: true)); await rest(); #expect(log.ran.isEmpty)     // 按着不放的不算
        enter(); #expect(await eventually { model.status == "已改名" } && log.ran == ["二期.txt"] && model.selected?.isDone == true && !model.isActionsOpen && panel.isOpen)
    }
    @Test func 就地填的能自己定提交按钮写什么() async throws {
        fill(row("1", act("设置别名", as: .edit(SearchEdit(text: "", button: "完成") { [log] in log.ran.append($0); return SearchOutcome(text: "已设置别名") })))); enter()
        let buttons = shown().elements.filter { $0.role == "AXButton" }.map(\.label)
        #expect(model.page?.title == "设置别名" && buttons.contains("完成") && !buttons.contains("设置别名"))
        try #require(panel.layerField.currentEditor() as? NSTextView).insertText("ht", replacementRange: NSRange(location: NSNotFound, length: 0)); enter()
        #expect(await eventually { log.ran == ["ht"] && model.status == "已设置别名" })
    }
    @Test func 拖来的文件不写进动作层的输入框() throws {
        fill(row("1", act("打开"), act("改名", as: .edit(SearchEdit(text: "a.pdf") { _ in SearchOutcome(text: "") })))); model.toggleActions()
        for title in ["", "改名"] {   // 筛选，改名
            #expect(model.page?.title == title); let editor = try #require(panel.layerField.currentEditor() as? NSTextView)
            #expect(panel.firstResponder === editor && editor.acceptableDragTypes.isEmpty && editor.registeredDraggedTypes.isEmpty)
            model.move(1); if title.isEmpty { enter() }
        }
    }
    @Test func 问着的时候点了撤销_提交不顶掉它_做完再按才改() async throws {
        let undoing = Gate(), log = log
        let edit = SearchEdit(text: "a.pdf") { _ in nil } confirm: { _ in "后缀从 .pdf 改成 .txt？" } commit: { log.ran.append($0); return SearchOutcome(text: "已改名") }
        fill(row("1", act("移走", as: .change { SearchOutcome(text: "已移走") { () throws(ActionError) in try await undoing.work() } })), row("2", act("改名", as: .edit(edit)))); enter()
        #expect(await eventually { model.statusButton == .undo }); model.move(1); enter()
        try #require(panel.layerField.currentEditor() as? NSTextView).insertText("b.txt", replacementRange: NSRange(location: 0, length: 5)); enter()
        func isAsking() -> Bool { if case .ask? = model.page?.content { true } else { false } }
        #expect(await eventually { isAsking() }); model.undo(); #expect(await eventually { undoing.asked == 1 }); enter(); await rest()
        #expect(log.beeps == 1 && log.ran.isEmpty && model.isWorking && model.page?.title == "改名" && model.page?.text == "b.txt")
        undoing.isOpen = true; #expect(await eventually { !model.isWorking } && log.said.last == "已撤销" && model.rows.first { $0.id.item == "1" }?.isDone == false)
        enter(); #expect(await eventually { isAsking() }); enter(); #expect(await eventually { log.ran == ["b.txt"] && model.status == "已改名" })
    }
    @Test func 没改名称就提交_等于放弃() {
        fill(row("1", act("改名", as: .edit(SearchEdit(text: "a.pdf") { _ in Issue.record("没有改"); return SearchOutcome(text: "") })))); enter(); enter()
        #expect(!model.isActionsOpen && !model.isWorking && panel.isOpen)
    }
    @Test func 要再确认的先问_取消就不做() async {
        fill(row("1", act("打开"), act("强制退出", "强制退出…", isDestructive: true, confirmation: "没保存的内容会丢失。"))); model.toggleActions(); model.move(1); enter()
        #expect(log.said.last == "强制退出，没保存的内容会丢失。")
        let view = shown(); #expect(view.texts.contains("没保存的内容会丢失。") && view.labeled("取消") != nil && view.elements.contains { $0.label == "强制退出" && $0.role == "AXButton" } && log.ran.isEmpty)
        view.labeled("取消")?.press(); #expect(model.page?.isMenu == true); enter(); enter(); #expect(await eventually { log.ran == ["强制退出"] } && !panel.isOpen)
    }

    // MARK: 打开别的窗口

    /// 复制：先选文件夹，再慢慢做。两步各自放行。
    private func copy(_ window: Gate, isCancelled: Bool = false, error: ActionError? = nil, undone: Log? = nil) -> SearchResult.Action {
        act("copy", "复制到…", opensWindow: true, progress: "正在复制", as: .change { [gate] () throws(ActionError) in
            await window.pass(); if isCancelled { throw .cancelled }
            try await gate.work(); if let error { throw error }
            return SearchOutcome(text: "已复制到「归档」", keepsRow: true) { undone?.ran.append("撤销") }
        })
    }
    /// 开始选文件夹：本应用到前台，面板失去键盘。
    private func choose(_ window: Gate) async { enter(); #expect(await eventually { window.asked == 1 }); log.front?(true); panel.resignKey(); #expect(panel.isOpen) }

    @Test(arguments: [[], [true], [true, false, true]]) func 取消选文件夹_键盘回到面板_词和选中都在(switches: [Bool]) async {
        let window = Gate(); fill(row("1"), row("2", copy(window, isCancelled: true))); press(#selector(NSResponder.moveDown(_:)))
        enter(); #expect(await eventually { window.asked == 1 } && log.watching == 1); panel.resignKey(); #expect(panel.isOpen)
        log.isHere = switches.isEmpty; switches.forEach { log.front?($0) }                                           // 没激活过，键盘在我们的窗口里；激活了，窗口关掉时键盘不在谁那里；中途去别处看了一眼又回来
        try? await Task.sleep(for: .milliseconds(250)); #expect(model.statusButton == nil && log.raised == 0)        // 还在选，不写「正在复制」
        window.isOpen = true; #expect(await eventually { log.raised == 1 && !model.isWorking } && log.watching == 0)
        #expect(panel.isOpen && panel.firstResponder === panel.field.currentEditor() && model.query == "报价" && panel.field.stringValue == "报价" && model.selection?.item == "2" && model.selected?.unavailable == nil && model.status == nil && told.shown.isEmpty)
        panel.resignKey(); #expect(!panel.isOpen)                                                                    // 之后就照常了
    }
    @Test func 拿回键盘后再失去就收起_照常做完_通知里能撤销() async {
        let window = Gate(), undone = Log(); fill(row("1", copy(window, undone: undone))); await choose(window)
        window.isOpen = true; #expect(await eventually { gate.asked == 1 }); panel.becomeKey(); #expect(model.status == "正在复制" && model.statusButton == .cancel && log.watching == 0)
        log.front = nil; panel.resignKey(); #expect(!panel.isOpen && told.shown.isEmpty); gate.isOpen = true
        #expect(await eventually { told.shown.count == 1 } && told.shown[0].notice.title == "已复制到「归档」" && told.shown[0].notice.button == "撤销" && log.raised == 0)
        told.shown.first?.press?(); #expect(await eventually { undone.ran == ["撤销"] })
    }
    @Test func 拿回键盘后还开着_结果写在底栏_Esc是取消() async {
        let window = Gate(); fill(row("1", copy(window))); await choose(window); window.isOpen = true
        #expect(await eventually { gate.asked == 1 }); panel.becomeKey(); escape(); #expect(await eventually { !model.isWorking } && panel.isOpen && model.status == nil)
        enter(); #expect(await eventually { gate.asked == 2 }); panel.resignKey(); #expect(panel.isOpen); panel.becomeKey(); gate.isOpen = true
        #expect(await eventually { model.status == "已复制到「归档」" } && model.statusButton == .undo && told.shown.isEmpty && panel.isOpen)
    }
    /// 激活本应用时系统可能对还握着键盘的面板再说一遍，那时窗口还没出来。
    @Test func 没失去过键盘_又说拿到了_不算窗口关了() async {
        let window = Gate(); fill(row("1", copy(window, isCancelled: true))); enter(); #expect(await eventually { window.asked == 1 })
        panel.becomeKey(); log.front?(true); panel.resignKey(); #expect(panel.isOpen); window.isOpen = true; #expect(await eventually { log.raised == 1 } && panel.isOpen)
    }
    @Test func 返回时在别的应用里_不抢键盘_面板收起_有结果或出错由通知说() async {
        let errors: [(ActionError?, String)] = [(nil, "已复制到「归档」"), (.failed(.file, "磁盘满了"), "没有完成：磁盘满了")]; gate.isOpen = true
        for (index, (error, text)) in errors.enumerated() {
            if !panel.isOpen { panel.begin() }
            let window = Gate(); told.shown = []; model.type("词\(index)"); fill(row("1", copy(window, error: error))); await choose(window)
            log.front?(false); window.isOpen = true
            #expect(await eventually { told.shown.map(\.notice.title) == [text] } && !panel.isOpen && log.watching == 0 && told.shown[0].notice.button == (error == nil ? "撤销" : nil))
        }
        // 「选其他应用…」：新打开的应用到了前面。
        for (index, error) in [nil, ActionError.failed(.file, "它打不开这个文件")].enumerated() {
            let window = Gate(); told.shown = []; panel.begin(); model.type("应用\(index)")
            fill(row("1", act("选其他应用…", opensWindow: true, as: .run { [log] () throws(ActionError) in await window.pass(); log.front?(false); if let error { throw error }; log.ran.append("打开") }))); await choose(window)
            window.isOpen = true; #expect(await eventually { !panel.isOpen }); await rest()
            #expect(log.ran == ["打开"] && told.shown.map(\.notice.title) == (error == nil ? [] : ["没有完成：它打不开这个文件"]))
        }
        #expect(log.raised == 0 && log.alerts.isEmpty)
    }
    /// 分享菜单不激活本应用，原来的应用一直在前台，点回去时没有通知。
    @Test func 从没激活过本应用_点回原来的应用_不抢键盘_面板收起() async {
        for error in [nil, ActionError.failed(.file, "它打不开这个文件")] {
            let menu = Gate(); told.shown = []; if !panel.isOpen { panel.begin(); model.type("词") }
            fill(row("1", act("分享…", opensWindow: true, as: .run { [log] () throws(ActionError) in await menu.pass(); log.ran.append("分享"); if let error { throw error } }))); enter()
            #expect(await eventually { menu.asked == 1 }); log.isHere = true; panel.resignKey(); #expect(panel.isOpen)   // 菜单出来了，键盘在它那里
            log.isHere = false; menu.isOpen = true; #expect(await eventually { !panel.isOpen } && log.watching == 0); await rest()
            #expect(told.shown.map(\.notice.title) == (error == nil ? [] : ["没有完成：它打不开这个文件"]))
        }
        #expect(log.ran == ["分享", "分享"] && log.raised == 0 && log.alerts.isEmpty)
    }
    @Test func 打开窗口的动作返回前收起了_就不拿回键盘() async {
        fill(row("1", act("分享…", opensWindow: true, as: .run { [gate, log] in await gate.pass(); log.ran.append("分享") }))); enter()
        #expect(await eventually { gate.asked == 1 } && panel.isOpen); panel.dismiss(); #expect(log.watching == 0); panel.begin(); gate.isOpen = true
        #expect(await eventually { log.ran == ["分享"] }); await rest(); #expect(log.raised == 0 && panel.isOpen)
    }
    @Test func 原来那一行还能用的_不标已处理_照常打开预览拖出() async {
        let undone = Log(); reason = nil; gate.isOpen = true
        func fill() { self.fill(row("1", verified: true, act("打开"), act("复制", as: .change { SearchOutcome(text: "已复制到「归档」", keepsRow: true) { undone.ran.append("撤销") } })), row("2")) }
        func copy() async { panel.perform(model.selected!.item.actions[1]); #expect(await eventually { model.status == "已复制到「归档」" } && model.statusButton == .undo) }
        fill(); await copy()
        #expect(model.selected?.isDone == false && model.selected?.unavailable == nil && model.selected?.item.accessories.isEmpty == true && model.hasMoreActions && model.selected?.item.quickLook != nil && model.selected?.item.dragFile != nil)
        #expect(model.togglePreview()); #expect(await eventually { model.quickLook != nil }); model.togglePreview()
        model.undo(); #expect(await eventually { undone.ran == ["撤销"] && !model.isWorking } && model.statusButton == nil); fill()
        await copy(); reason = "文件不在原处了"; enter(); #expect(await eventually { model.selected?.unavailable == "文件不在原处了" } && log.ran.isEmpty)
        model.undo(); #expect(await eventually { undone.ran.count == 2 && !model.isWorking }); fill(); #expect(model.selected?.unavailable == "文件不在原处了")   // 原件没了，撤销复制也变不回来
        model.type("词"); reason = nil; fill(); await copy(); enter(); #expect(await eventually { log.ran == ["打开"] } && !panel.isOpen)
    }

    // MARK: 拖出

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent { NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
    /// 第几行的中间，窗口坐标。
    private func middle(of row: Int) -> CGPoint { CGPoint(x: 200, y: panel.frame.height - SearchLayout.input - (model.blocks.first?.title == nil ? 0 : GroupHeight) - SearchLayout.padding - 44 * CGFloat(row) - 22) }
    private let GroupHeight: CGFloat = 28
    @Test func 按下就复核_通过了才拖得起来_行上不拖窗口() async {
        var lifted: [NSDraggingItem] = []; panel.lift = { item, _ in lifted.append(item) }
        fill(row(verified: true), row("2")); panel.layoutIfNeeded()
        let at = middle(of: 0), away = CGPoint(x: at.x + 30, y: at.y)
        panel.sendEvent(mouse(.leftMouseDown, at)); #expect(!panel.isMovableByWindowBackground)
        #expect(await eventually { gate.asked == 1 }); panel.sendEvent(mouse(.leftMouseDragged, away)); #expect(lifted.isEmpty)
        gate.isOpen = true; await rest(); panel.sendEvent(mouse(.leftMouseDragged, CGPoint(x: at.x + 2, y: at.y))); #expect(lifted.isEmpty)   // 手抖
        panel.sendEvent(mouse(.leftMouseDragged, away)); #expect(lifted.count == 1 && (lifted[0].item as? NSURL)?.lastPathComponent == "1.pdf")
        panel.sendEvent(mouse(.leftMouseDragged, away)); panel.sendEvent(mouse(.leftMouseUp, away)); #expect(lifted.count == 1)
        reason = "文件不在原处了"; panel.sendEvent(mouse(.leftMouseDown, at)); #expect(await eventually { model.rows[0].unavailable == "文件不在原处了" })
        panel.sendEvent(mouse(.leftMouseDragged, away)); #expect(lifted.count == 1); panel.sendEvent(mouse(.leftMouseUp, away))
        panel.sendEvent(mouse(.leftMouseDown, CGPoint(x: 10, y: panel.frame.height - 30))); #expect(panel.isMovableByWindowBackground); panel.sendEvent(mouse(.leftMouseUp, .zero))
    }
    @Test func 拖出只给复制() { #expect(unsafe panel.draggingSession(unsafeBitCast(NSObject(), to: NSDraggingSession.self), sourceOperationMaskFor: .outsideApplication) == .copy) }
    /// 把第一行拖起来，还没离开面板。
    private func carry() async {
        panel.lift = { _, _ in }; fill(row(), row("2")); panel.layoutIfNeeded(); let at = middle(of: 0)
        panel.sendEvent(mouse(.leftMouseDown, at)); await rest(); panel.sendEvent(mouse(.leftMouseDragged, CGPoint(x: at.x + 30, y: at.y)))
    }
    private func move(to point: CGPoint) { unsafe panel.draggingSession(unsafeBitCast(NSObject(), to: NSDraggingSession.self), movedTo: point) }
    private func land(_ operation: NSDragOperation) { unsafe panel.draggingSession(unsafeBitCast(NSObject(), to: NSDraggingSession.self), endedAt: outside, operation: operation) }
    private var inside: CGPoint { CGPoint(x: panel.frame.midX, y: panel.frame.midY) }
    private var outside: CGPoint { CGPoint(x: panel.frame.maxX + 20, y: panel.frame.midY) }
    private var isHidden: Bool { panel.isAside && panel.alphaValue == 0 && panel.ignoresMouseEvents }
    private var isShown: Bool { !panel.isAside && panel.alphaValue == 1 && !panel.ignoresMouseEvents }
    @Test func 拖出面板边缘才让开_经过原处不回来_放成了就收起() async {
        await carry(); move(to: inside); #expect(isShown)
        move(to: outside); #expect(isHidden && panel.isOpen); move(to: inside); #expect(isHidden)
        land(.copy); #expect(!panel.isOpen && isShown)
        panel.begin(); move(to: outside); land(.copy); #expect(panel.isOpen && isShown)   // 上一次拖动的尾巴，与这次打开无关
    }
    @Test func 没放成_面板回来_词和选中都在_之后照常收起() async {
        await carry(); move(to: outside); panel.resignKey(); #expect(panel.isOpen && isHidden)   // 途中经过的应用到了前台
        land([]); #expect(panel.isOpen && isShown && log.raised == 1)
        #expect(model.query == "报价" && panel.field.stringValue == "报价" && model.selection?.item == "1" && panel.firstResponder === panel.field.currentEditor())
        move(to: outside); #expect(isShown); panel.resignKey(); #expect(!panel.isOpen)
    }
    @Test func 拖到一半收起或又叫出来_面板都看得见() async {
        await carry(); move(to: outside); panel.dismiss(); #expect(isShown); land([]); #expect(!panel.isOpen && log.raised == 0)
        panel.begin(); model.type("报价"); await carry(); move(to: outside); #expect(isHidden)
        panel.present(); #expect(isShown); move(to: outside); #expect(isShown); land(.copy); #expect(panel.isOpen)
    }
    @Test func 看得见时再按一次热键就收起_没有键盘也收_让开着的叫回来() async {
        var isOnScreen = false; panel.isOnScreen = { isOnScreen }
        panel.dismiss(); panel.present(); #expect(panel.isOpen && log.raised == 1)
        isOnScreen = true; panel.present(); #expect(!panel.isOpen && log.raised == 1)
        panel.present(); #expect(panel.isOpen && log.raised == 2)
        panel.closesOnResignKey = false; panel.resignKey(); #expect(panel.isOpen)
        panel.present(); #expect(!panel.isOpen && log.raised == 2)
        panel.begin(); model.type("报价"); await carry(); move(to: outside); #expect(isHidden)
        panel.present(); #expect(panel.isOpen && isShown && log.raised == 3)
    }
    @Test func 自己拖出去的又经过面板时不收() {
        let board = NSPasteboard(name: .init("drag.\(UUID().uuidString)")), drag = FakeDrag(board); defer { board.releaseGlobally() }
        #expect(IntakeDrop.operation(drag, on: panel) == .copy); drag.draggingSource = panel; #expect(IntakeDrop.operation(drag, on: panel) == [])
        drag.draggingSource = NSView(); #expect(IntakeDrop.operation(drag, on: panel) == .copy)
    }

    // MARK: 右键菜单。只造不弹。

    /// 屏幕上从上到下各行盖着的那层，已换成只记不弹。
    private func menuViews(_ popped: @escaping (NSMenu, CGPoint) -> Void = { _, _ in }) async -> [RowMenuView] {
        let views = await panel.rowMenuViews(count: model.rows.count)
        for view in views { view.pop = { [panel] menu, event, _ in popped(menu, panel.convertPoint(toScreen: event.locationInWindow)) } }
        return views
    }
    private func click(_ type: NSEvent.EventType = .rightMouseDown, _ point: CGPoint = .zero, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    /// 现在分发的是这个事件时，窗口里这一点归谁。
    private func hit(_ event: NSEvent?, _ views: [RowMenuView], at point: CGPoint) -> NSView? {
        for view in views { view.event = { event } }
        let root = panel.contentView!
        return root.hitTest(root.superview!.convert(point, from: nil))
    }
    @Test func 右键与Control点按才落在行上的那层_点按拖动悬停都穿过去() async throws {
        fill(row("1"), row("2")); let views = await menuViews(), at = middle(of: 1)
        for (event, isMine) in [(click(), true), (click(.leftMouseDown, at, .control), true), (click(.leftMouseDown), false), (click(.leftMouseDown, at, .command), false), (click(.leftMouseDragged), false), (click(.leftMouseUp), false), (click(.mouseMoved), false), (nil, false)] as [(NSEvent?, Bool)] {
            #expect((hit(event, views, at: at) === views[1]) == isMine, "\(String(describing: event))")
            #expect(isMine || hit(event, views, at: at) != nil && !(hit(event, views, at: at) is RowMenuView))
        }
        #expect(views.allSatisfy { !$0.mouseDownCanMoveWindow && $0.menu == nil })
    }
    @Test func 动作层盖住的那几行_右键不落到下面() async {
        // 有预览栏时动作层盖在它上面，碰不到行。
        func plain(_ id: String) -> SearchResult { var row = row(id, act("打开"), act("复制"), act("改名")); row.preview = nil; return row }
        fill(plain("1"), plain("2"), plain("3"), plain("4"), plain("5")); model.toggleActions()
        let views = await menuViews(), layer = SearchLayout.layerFrame(of: model).insetBy(dx: 3, dy: 3); var under = 0
        for x in stride(from: layer.minX, through: layer.maxX, by: 10) {
            for y in stride(from: layer.minY, through: layer.maxY, by: 5) {
                let at = CGPoint(x: x, y: y)
                if views.contains(where: { $0.convert($0.bounds, to: nil).contains(at) }) { under += 1 }
                #expect(!(hit(click(), views, at: at) is RowMenuView), "\(at)")
            }
        }
        #expect(under > 100)
        #expect(hit(click(), views, at: middle(of: 1)) === views[1])
    }
    /// 交入的内容盖上来时，下面的行只是看不见，还在原处。
    @Test func 看着交入的内容时_右键不落到藏着的行() async throws {
        let board = NSPasteboard(name: .init("row.menu.\(UUID().uuidString)")), ledger = Ledger(); defer { board.releaseGlobally() }
        let intake = IntakeModel(center: CommandRouter.stub(), owner: ledger.host, focus: FakeDesk().focus, access: .init(files: { nil }, images: { nil }, board: { board }, isDenied: { false }, enable: { _ in }))
        fill(row("1"), row("2")); let shown = Offstage(SearchView(model: model, field: NSTextField(), intake: intake) {} run: { _ in }, width: SearchLayout.width, height: SearchLayout.height(of: model))
        func isHit() async -> Bool {
            for _ in 0..<20 { shown.view.layoutSubtreeIfNeeded(); await rest() }
            let views = RowMenuView.all(in: shown.view), at = middle(of: 1); for view in views { view.event = { [event = click()] in event } }
            #expect(views.count == 2); return shown.view.hitTest(shown.view.superview?.convert(at, from: nil) ?? at) is RowMenuView
        }
        #expect(await isHit()); intake.isHovering = true; #expect(await !isHit())
        intake.isHovering = false; #expect(await isHit()); intake.take(.text("一段文字")); #expect(intake.isShowing); #expect(await !isHit())
        intake.clear()
    }
    @Test func 右键没选中的行_先选中它再出同一份菜单_做的是它的() async throws {
        func actions(_ id: String) -> [SearchResult.Action] {
            var trash = act("移走\(id)", isDestructive: true); trash.startsGroup = true
            return [act("打开\(id)"), act("复制\(id)"), trash]
        }
        var first = row("1"), second = row("2"); first.actions = actions("一"); second.actions = actions("二"); fill(first, second)
        var menus: [NSMenu] = []; let views = await menuViews { menu, _ in menus.append(menu) }
        model.toggleActions(); #expect(model.selected?.item.title == "标题1" && model.isActionsOpen)
        views[1].rightMouseDown(with: click())
        #expect(model.selected?.item.title == "标题2" && !model.isActionsOpen && menus.count == 1 && log.ran.isEmpty && panel.isOpen)
        #expect(menus[0].items.map { $0.isSeparatorItem ? "—" : $0.title } == ["打开二", "复制二", "—", "移走二"])
        #expect(menus[0].items.map { $0.attributedTitle?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .failure } == [false, false, false, true])
        menus[0].performActionForItem(at: 1); #expect(await eventually { log.ran == ["复制二"] })
    }
    @Test func Control点按同右键() async {
        fill(row("1"), row("2")); var count = 0; let views = await menuViews { _, _ in count += 1 }
        views[1].mouseDown(with: click(.leftMouseDown, .zero, .control)); #expect(count == 1 && model.selected?.item.title == "标题2")
    }
    /// 换到有预览的行面板会变高，原点跟着往下挪。
    @Test func 选中后面板变高了_菜单仍在点的那一处() async {
        var plain = row("1"); plain.preview = nil; fill(plain, row("2"))
        var spots: [CGPoint] = []; let views = await menuViews { _, at in spots.append(at) }, at = middle(of: 1), old = panel.frame, screen = panel.convertPoint(toScreen: at)
        views[1].rightMouseDown(with: click(.rightMouseDown, at))
        #expect(panel.frame.height > old.height && panel.frame.maxY == old.maxY && spots == [screen])
    }
    @Test func 菜单开着时换了批_点的那一行没了就不做_还在就仍做它的() async throws {
        fill(row("1", act("一")), row("2", act("二"))); var menus: [NSMenu] = []; let views = await menuViews { menu, _ in menus.append(menu) }
        views[1].rightMouseDown(with: click()); model.select(model.rows[0].id)
        menus[0].performActionForItem(at: 0); #expect(await eventually { log.ran == ["二"] })
        panel.begin(); model.type("词"); fill(row("1", act("一")), row("2", act("二"))); let again = await menuViews { menu, _ in menus.append(menu) }
        again[1].rightMouseDown(with: click()); model.type("别的"); fill(row("1", act("一")))
        try #require(menus.last).performActionForItem(at: 0); await rest(); #expect(log.ran == ["二"] && model.selected?.item.title == "标题1")
    }
    @Test func 失效的行_选中它_不出菜单() async {
        var gone = row("2"); gone.unavailable = "已移走"; fill(row("1"), gone)
        var count = 0; let views = await menuViews { _, _ in count += 1 }
        views[1].rightMouseDown(with: click()); #expect(count == 0 && model.selected?.item.title == "标题2")
    }

    // MARK: 旁白与鼠标

    @Test func 到齐后停一下念一次各类几条_重查不再念() async {
        panel.pause = .milliseconds(20); model.type("词")
        var folder = row("夹"); folder.category = .folders
        source.update.last!(.partial([folder])); await rest(); await rest(); #expect(log.said.isEmpty)
        source.update.last!(SearchBatch(items: [folder, row()], isFinal: true, counts: [.folders: SearchCount(value: 3, isExact: true), .files: SearchCount(value: 200, isExact: false)]))
        #expect(await eventually { log.said == ["文件夹 3 项，文件 200 多项"] })
        source.update.last!(.finished([folder, row()])); await rest(); await rest(); #expect(log.said.count == 1)
        model.type("词词"); fill(); #expect(await eventually { log.said.count == 2 } && log.said[1] == "没有结果，清除输入，按钮")
    }
    @Test func 跨组时先念组名_文件夹念文件夹() {
        var a = row("夹"), b = row("夹二"); a.category = .folders; b.category = .folders; a.subtitle = nil
        fill(a, b, row("文"), row("文二"))
        for _ in 0..<3 { press(#selector(NSResponder.moveDown(_:))) }; press(#selector(NSResponder.moveUp(_:)))
        #expect(log.said == ["文件夹，标题夹二，测试", "文件，标题文，测试", "标题文二，测试", "标题文，测试"])
        #expect((shown().labeled("标题夹")?.value as? String)?.contains("文件夹") == true)
    }
    @Test func 走到猜的应用时念可能是() {
        var guess = row("猜"); guess.category = .apps; guess.isGuess = true
        fill(row("文"), guess); press(#selector(NSResponder.moveDown(_:))); press(#selector(NSResponder.moveUp(_:)))
        #expect(log.said == ["标题猜，可能是，测试", "文件，标题文，测试"])
    }
    @Test func 动作是旁白的自定操作_与动作层同一份() async throws {
        var folder = row("1", act("打开"), act("复制文件"), act("复制路径"), act("改名", "改名…", as: .edit(SearchEdit(text: "a") { _ in SearchOutcome(text: "") })))
        folder.enter = SearchToken(id: "1", source: "a", title: "标题1", symbol: "folder", value: "at:1", trail: []); fill(folder); let list = shown()
        let actions = try #require(list.labeled("标题1")).actions; #expect(actions.map(\.name) == ["进入「标题1」⌘↓", "复制文件", "复制路径", "改名…"], "\(actions.map(\.name))")
        _ = actions[3].handler?(); #expect(await eventually { model.page?.title == "改名" })
    }
    @Test func 底栏的更多动作能点() throws {
        fill(row("1", act("打开"), act("复制文件"))); try #require(shown().labeled("更多动作")).press(); #expect(model.isActionsOpen)
    }
}

extension SearchPanel {
    /// 各行盖着的、接右键的那层，从上到下。只排版，不上屏。
    func rowMenuViews(count: Int) async -> [RowMenuView] {
        let root = contentView!
        func sorted() -> [RowMenuView] { root.layoutSubtreeIfNeeded(); return RowMenuView.all(in: root).sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY } }
        #expect(await eventually { sorted().count == count })
        return sorted()
    }
}
extension RowMenuView {
    static func all(in view: NSView) -> [RowMenuView] { (view as? RowMenuView).map { [$0] } ?? view.subviews.flatMap(all) }
}
