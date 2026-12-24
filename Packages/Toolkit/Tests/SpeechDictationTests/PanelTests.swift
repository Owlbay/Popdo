import AppKit
import Contracts
import Look
import SpeechCommon
@testable import SpeechDictation
import SwiftUI
import Testing
import ToolkitTestSupport

/// 全部离屏排版，不显示任何窗口。
@MainActor @Suite("听写：浮条与结果面板") struct PanelTests {
    private func strip(_ state: PanelState.Strip) -> Offscreen {
        let model = PanelModel()
        model.state.strip = state
        return .host(StripView(model: model))
    }
    @Test("浮条：没草稿 340 × 48，有草稿 420 宽；长草稿最多四行") func stripSize() {
        #expect(strip(.listening(.init(isHold: false, key: "⌃⌘M"))).size == CGSize(width: 340, height: 48))
        #expect(strip(.listening(.init(isHold: true, seconds: 42, levels: Array(repeating: 1, count: 30)))).size == CGSize(width: 340, height: 48))
        #expect(strip(.transcribing(draft: "")).size == CGSize(width: 340, height: 48))
        let one = strip(.listening(.init(isHold: false, key: "⌃⌘M", draft: "周四下午"))).size, long = String(repeating: "周四下午三点交付，", count: 40)
        #expect(one.width == 420 && (84...92).contains(one.height))
        #expect((130...165).contains(strip(.transcribing(draft: long)).size.height))
    }
    @Test("浮条上的字与按钮") func stripWords() {
        func names(_ state: PanelState.Strip) -> [String] { strip(state).elements.compactMap { $0.label ?? $0.value as? String }.filter { !$0.isEmpty } }
        let press = names(.listening(.init(isHold: false, key: nil))), hold = names(.listening(.init(isHold: true, seconds: 41)))
        #expect(press.contains("正在收音") && press.contains("正在听") && press.contains("停止") && press.contains("取消") && !press.contains("松开停止"))
        #expect(hold.contains("松开停止") && hold.contains("还剩 4 秒") && hold.contains("停止") && hold.contains("取消"))
        #expect(names(.transcribing(draft: "周四")).contains("正在转写"))
    }
    @Test("按钮按下去发出对应的命令") func stripButtons() throws {
        let model = PanelModel()
        var sent: [PanelCommand] = []
        model.send = { sent.append($0) }
        model.state.strip = .listening(.init(isHold: true))
        let view = Offscreen.host(StripView(model: model))
        try #require(view.elements.last { $0.label == "停止" }).press()
        try #require(view.elements.last { $0.label == "取消" }).press()
        #expect(sent == [.stop, .cancel])
    }
    @Test("提示：文案、按钮与标记照画板；两行的高 60", arguments: [
        (Tip.denied(.microphone), "没有麦克风权限", "去允许", "mic.slash"), (.denied(.speechRecognition), "没有语音识别权限", "去允许", "exclamationmark.triangle"),
        (.busy("录屏"), "录屏正在用麦克风", "回到录屏", "mic.slash"), (.noSound, "没听到声音", "重录", "mic.slash"),
        (.noMicrophone, "没有可用的麦克风", "选麦克风…", "mic.slash"), (.unsupported, "系统识别不了这种语言", "更换…", "exclamationmark.triangle"),
        (.failed(title: "没收到完整结果", detail: "服务可能已处理过", canResend: true), "没收到完整结果", "重新发送…", "exclamationmark.triangle"),
        (.noService, "还没有转写服务", "添加服务…", "exclamationmark.triangle"), (.blocked(service: "旧接口", reason: "密钥无效"), "旧接口", "服务设置…", "exclamationmark.triangle"), (.pressAgain("⌃⌘M"), "重新按住 ⌃⌘M 说话", nil, "mic"),
    ] as [(Tip, String, String?, String)]) func tips(_ tip: Tip, _ text: String, _ button: String?, _ symbol: String) {
        var sent: [PanelCommand] = []
        let content = PanelWindows.content(tip, button != nil) { sent.append($0) }, view = Offscreen.host(StatusStrip(content, kind: .notice, width: 340))
        #expect(content.text == text && tip.button == button)
        guard case .symbol(symbol, _) = content.lead else { Issue.record("标记不对"); return }
        #expect(view.size == CGSize(width: 340, height: tip.detail == nil ? 48 : 60))
        view.elements.filter { $0.role == .button }.forEach { $0.press() }
        #expect(sent == (button == nil ? [.dismiss] : [.act, .dismiss]))
    }

    private func panel(_ review: PanelState.Review) -> (panel: ReviewPanel, model: PanelModel) {
        let model = PanelModel()
        model.state.review = review
        let panel = ReviewPanel(content: PanelHost(rootView: ReviewView(model: model)), style: .init(takesKeyboard: true))
        panel.contentView?.layoutSubtreeIfNeeded()
        return (panel, model)
    }
    private func names(_ panel: ReviewPanel) -> [String] { panel.stops.map { ($0 as? NSButton)?.cell?.accessibilityLabel() ?? "文字" } }

    @Test("结果面板宽 460；警告条多出 62；文字多了先长高再滚动") func reviewSize() {
        let plain = panel(.init(text: "周四下午三点交付")).panel.frame.size, warned = panel(.init(text: "字", note: .blocked(.secure))).panel.frame.size
        let long = panel(.init(text: String(repeating: "周四下午三点交付，测试环境的账号今晚发出来。", count: 40))).panel.frame.size
        #expect(plain == CGSize(width: 460, height: 162))
        #expect(warned.height == plain.height + 62)
        #expect((300...340).contains(long.height))
    }
    @Test("键盘：Tab 依次走过文字与各按钮，回车交付，Esc 放弃") func keyboard() throws {
        let (panel, model) = panel(.init(text: "字", note: Note(text: "插入需要「辅助功能」权限", hasAllow: true), target: "文本编辑", canTranslate: true, canRedo: true))
        var sent: [PanelCommand] = []
        panel.send = { sent.append($0) }; model.send = { sent.append($0) }
        #expect(names(panel) == ["文字", "放弃", "去允许", "翻译", "重录", "复制", "插入到「文本编辑」"])
        panel.focusText()
        let text = try #require(panel.firstResponder as? ReviewTextView)
        text.doCommand(by: #selector(NSResponder.insertNewline))
        text.doCommand(by: #selector(NSResponder.cancelOperation))
        #expect(sent == [.deliver, .discard])
        text.doCommand(by: #selector(NSResponder.insertTab))
        #expect((panel.firstResponder as? NSButton)?.cell?.accessibilityLabel() == "放弃")
        panel.selectPreviousKeyView(nil); panel.selectPreviousKeyView(nil)
        #expect((panel.firstResponder as? NSButton)?.cell?.accessibilityLabel() == "插入到「文本编辑」")
        func press(_ code: UInt16) { panel.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!) }
        press(36); press(53); press(48)
        #expect(sent == [.deliver, .discard, .deliver, .discard] && panel.firstResponder === text)
    }
    /// 一收到键就按下的按钮。不上屏的窗口里系统按钮不理空格，用它代替。
    private final class Pressable: NSView {
        private let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with event: NSEvent) { run() }
    }
    /// 替身键盘：记着哪些键真的按着，再照系统的规矩派事件，按着 ⌘ 时的抬起不派。
    @MainActor private final class Keyboard {
        let panel: ReviewPanel
        private var down: Set<UInt16> = [], hasCommand = false
        init(_ panel: ReviewPanel) { self.panel = panel; panel.isDown = { [weak self] in self?.down.contains($0) == true } }
        func press(_ code: UInt16, repeats: Int = 0) {
            down.insert(code)
            for turn in 0...repeats { panel.sendEvent(PanelTests.key(code, flags: hasCommand ? .command : [], repeats: turn > 0)) }
        }
        func hold(_ code: UInt16) { panel.sendEvent(PanelTests.key(code, flags: hasCommand ? .command : [], repeats: true)) }
        func lift(_ code: UInt16) { down.remove(code); if !hasCommand { panel.sendEvent(PanelTests.key(code, .keyUp)) } }
        func command(_ isOn: Bool) { hasCommand = isOn; panel.sendEvent(PanelTests.key(55, .flagsChanged, flags: isOn ? .command : [])) }
    }
    private static func key(_ code: UInt16, _ type: NSEvent.EventType = .keyDown, flags: NSEvent.ModifierFlags = [], repeats: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: code == 49 ? " " : "", charactersIgnoringModifiers: code == 49 ? " " : "", isARepeat: repeats, keyCode: code)!
    }
    /// 按下回车，连发几次，看交付了几次、什么时候算抬起。焦点放在按钮上，免得经过输入法。
    @Test("回车按住不放只交付一次，抬起才算完；键盘给了别处、面板关了、不等了都不算抬起") func release() async throws {
        for way in 0..<4 {
            let (panel, model) = panel(.init(text: "字", target: "文本编辑"))
            var sent: [PanelCommand] = [], answer: Bool?
            panel.send = { sent.append($0) }; model.send = { sent.append($0) }
            panel.focusText(); panel.selectPreviousKeyView(nil)
            let keyboard = Keyboard(panel)
            #expect(await panel.keyReleased())   // 没按着就不用等
            keyboard.press(36, repeats: 3)
            #expect(sent == [.deliver])
            let wait = Task { answer = await panel.keyReleased() }
            for _ in 0..<20 { await Task.yield() }
            #expect(answer == nil)
            switch way {
            case 0: keyboard.lift(36)
            case 1: panel.resignKey()
            case 2: panel.close()
            default: wait.cancel()
            }
            try #require(await eventually { answer == (way == 0) }, "\(way)")
            if way == 0 { #expect(await panel.keyReleased()) }
        }
    }
    @Test("⌘⏎ 不交付；它的抬起系统不派来，也不会让后面的交付一直等") func commandReturn() async throws {
        let (panel, model) = panel(.init(text: "字", target: "文本编辑")), keyboard = Keyboard(panel)
        var sent: [PanelCommand] = [], answer: Bool?
        panel.send = { sent.append($0) }; model.send = { sent.append($0) }
        panel.focusText(); panel.selectPreviousKeyView(nil)
        // 松开 ⏎ 时 ⌘ 还按着：没有任何事件，问的时候自己看出来。
        keyboard.command(true); keyboard.press(36); keyboard.lift(36)
        let first = Task { answer = await panel.keyReleased() }
        defer { first.cancel() }
        try #require(await eventually { answer == true })
        keyboard.command(false)
        #expect(sent.isEmpty)
        // 按下 ⏎ 交付，已经在等了才按 ⌘ 再松 ⏎：松开 ⌘ 时看出来。
        answer = nil
        keyboard.press(36)
        let second = Task { answer = await panel.keyReleased() }
        defer { second.cancel() }
        keyboard.command(true)
        for _ in 0..<20 { await Task.yield() }
        #expect(answer == nil && sent == [.deliver])   // ⏎ 还真的按着
        keyboard.lift(36); keyboard.command(false)
        #expect(await eventually { answer == true })
    }
    @Test("按住 Esc 或在「放弃」上按住空格：当场看不见，抬起才关窗，连发的都吞掉；键盘给了别处就直接关", arguments: [53, 49] as [UInt16]) func leaving(_ code: UInt16) async throws {
        for way in 0..<3 {
            let (panel, _) = panel(.init(text: "字", target: "文本编辑")), keyboard = Keyboard(panel), windows = PanelWindows()
            var discards = 0, closes = 0, presses = 0
            panel.onClose = { closes += 1 }
            windows.review = panel
            panel.send = { if $0 == .discard { discards += 1; windows.show(PanelState()) } }
            panel.focusText(); panel.selectNextKeyView(nil)   // 焦点在「放弃」上
            if code == 49 {
                let button = Pressable { presses += 1; panel.send(.discard) }
                panel.contentView?.addSubview(button); panel.makeFirstResponder(button)
            }
            keyboard.press(code)
            for _ in 0..<3 { keyboard.hold(code) }
            for _ in 0..<20 { await Task.yield() }
            #expect(presses == (code == 49 ? 1 : 0))   // 连发的空格不再传给按钮
            #expect(discards == 1 && closes == 0 && panel.alphaValue == 0 && panel.ignoresMouseEvents && windows.review == nil)
            switch way {
            case 0: keyboard.lift(code)
            case 1: panel.resignKey()
            default: keyboard.command(true); keyboard.lift(code); keyboard.press(0)   // 抬起没派来，再按别的键也能收场
            }
            #expect(await eventually { closes == 1 }, "\(way)")
        }
        // 用鼠标点的 ×：没有键按着，当场关。
        let (panel, _) = panel(.init(text: "字")), windows = PanelWindows()
        var closes = 0
        panel.onClose = { closes += 1 }
        _ = Keyboard(panel); windows.review = panel
        windows.show(PanelState())
        #expect(closes == 1)
    }
    @Test("收下以后字不能改、按钮按不动") func busy() throws {
        let (panel, model) = panel(.init(text: "字", target: "文本编辑", canTranslate: true, canRedo: true))
        panel.focusText()
        let text = try #require(panel.firstResponder as? ReviewTextView)
        #expect(text.isEditable)
        model.state.review?.isBusy = true
        panel.contentView?.layoutSubtreeIfNeeded()
        #expect(!text.isEditable && names(panel) == ["文字", "放弃"])   // 停用的按钮 Tab 也走不到
        model.state.review?.isBusy = false
        panel.contentView?.layoutSubtreeIfNeeded()
        #expect(text.isEditable && names(panel).last == "插入到「文本编辑」")
    }
    @Test("改字随时报回；粘进来的换行换成空格；换字不往回报") func editing() throws {
        let (panel, model) = panel(.init(text: "周四"))
        var sent: [PanelCommand] = []
        model.send = { sent.append($0); if case .edit(let text) = $0 { model.state.review?.text = text } }
        panel.focusText()
        let text = try #require(panel.firstResponder as? ReviewTextView)
        text.insertText("下午", replacementRange: NSRange(location: 2, length: 0))
        #expect(sent == [.edit("周四下午")])
        text.insertText("三点\r\n交付\n", replacementRange: NSRange(location: 4, length: 0))
        #expect(text.string == "周四下午三点 交付" && !text.string.contains("\n"))
        let count = sent.count
        text.replace(with: "新的一段")
        #expect(sent.count == count && text.selectedRange() == NSRange(location: 4, length: 0))
    }
    @Test("正在组词时来了新的一段：组着的字不重复，新的不丢") func composing() throws {
        let (panel, model) = panel(.init(text: "周四"))
        model.send = { if case .edit(let text) = $0 { model.state.review?.text = text } }
        panel.focusText()
        let text = try #require(panel.firstResponder as? ReviewTextView)
        text.setMarkedText("xia", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: 2, length: 0))
        let now = text.string
        #expect(text.hasMarkedText() && now == "周四xia")
        text.replace(with: now + "新的一段")
        #expect(!text.hasMarkedText() && text.string == "周四xia新的一段")
    }
    @Test("组词时输入法没用掉的回车、Esc 不算交付与放弃，组着的字还在") func composingKeys() throws {
        let (panel, model) = panel(.init(text: "周四"))
        var sent: [PanelCommand] = []
        panel.send = { sent.append($0) }
        model.send = { if case .edit(let text) = $0 { model.state.review?.text = text } else { sent.append($0) } }
        panel.focusText()
        let text = try #require(panel.firstResponder as? ReviewTextView)
        text.setMarkedText("xia", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: 2, length: 0))
        for key in [#selector(NSResponder.insertNewline), #selector(NSResponder.insertLineBreak), #selector(NSResponder.cancelOperation)] { text.doCommand(by: key) }
        panel.cancelOperation(nil)
        #expect(sent.isEmpty && text.hasMarkedText() && text.string == "周四xia")
        text.unmarkText()   // 字定下来以后照常
        text.doCommand(by: #selector(NSResponder.insertNewline))
        text.doCommand(by: #selector(NSResponder.cancelOperation))
        panel.cancelOperation(nil)
        #expect(sent == [.deliver, .discard, .discard])
    }
    @Test("位置：居中、离底 140；结果面板开着时浮条让到它上面，放不下就到下面") func places() {
        let area = CGRect(x: 0, y: 50, width: 1000, height: 700)
        #expect(PanelWindows.place(CGSize(width: 420, height: 48), in: area, above: nil) == CGRect(x: 290, y: 190, width: 420, height: 48))
        let review = CGRect(x: 100, y: 190, width: 460, height: 162)
        #expect(PanelWindows.place(CGSize(width: 340, height: 48), in: area, above: review) == CGRect(x: 160, y: 364, width: 340, height: 48))
        #expect(PanelWindows.place(CGSize(width: 340, height: 48), in: area, above: CGRect(x: 100, y: 560, width: 460, height: 162)).maxY == 548)
    }
    @Test("音量换成高度：安静是零，说话声居中，很响到顶") func levels() {
        #expect(SampleTap.height(0) == 0 && SampleTap.height(0.001) == 0 && SampleTap.height(1) == 1)
        #expect((0.4...0.6).contains(SampleTap.height(0.03)))
    }
}
