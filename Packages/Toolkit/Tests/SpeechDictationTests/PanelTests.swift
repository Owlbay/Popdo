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
        (.noService, "还没有转写服务", "添加服务…", "exclamationmark.triangle"), (.pressAgain("⌃⌘M"), "重新按住 ⌃⌘M 说话", nil, "mic"),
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
