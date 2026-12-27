import AppKit
import Contracts
import Look
import SpeechCommon
@testable import SpeechDictation
import SwiftUI
import Testing
import ToolkitTestSupport
import Words

/// 英文比中文长，浮条、提示、结果面板的每种状态都要放得下。界面语言一个进程只定一次，另起一个英文的来量。
@MainActor @Suite("听写：英文界面放得下") struct EnglishTests {
    private static func stripFaults() -> [String] {
        let levels = Array(repeating: 0.6, count: 30), draft = "周四下午三点交付"
        var found: [String] = [], widths: [Bool: Set<CGFloat>] = [:]
        var states: [PanelState.Strip] = [.transcribing(draft: ""), .transcribing(draft: draft)]
        for isHold in [false, true] {
            for seconds in [0, 8, 41, 44] {
                for key in ["⌃⌘M", "⌃⌥⇧⌘M", nil] {
                    for text in ["", draft] { states.append(.listening(.init(isHold: isHold, key: key, draft: text, seconds: seconds, levels: levels))) }
                }
            }
        }
        for state in states {
            let model = PanelModel()
            model.state.strip = state
            let view = Offscreen.host(StripView(model: model)), width = view.size.width
            widths[view.size.height > 48, default: []].insert(width)
            // 挤不下时整行向两边撑出去：最右的「取消」离右边少于 8。
            let cancel = view.elements.last { $0.label == "Cancel" }?.frame.maxX ?? .infinity
            let isInside = view.elements.allSatisfy { $0.frame.isNull || $0.frame.minX >= -0.5 && $0.frame.maxX <= width + 0.5 }
            if cancel > width - 7.5 || !isInside { found.append("\(state) \(width) \(cancel)") }
        }
        // 收音中途、转写时都是同一个宽。
        if widths.values.contains(where: { $0.count != 1 }) { found.append("宽度会跳：\(widths)") }
        return found
    }
    private static func tipFaults() -> [String] {
        let tips: [Tip] = [.denied(.microphone), .denied(.speechRecognition), .busy("Screen Recording"), .noSound, .noMicrophone, .unsupported, .unavailable, .noResult,
                           .noService, .unanswered, .unsent(.locked), .unsent(.asleep), .unsent(.disconnected), .unsent(.revoked), .pressAgain("⌃⌥⇧⌘M"), .pressAgain(nil)]
        var found: [String] = []
        for tip in tips {
            let content = PanelWindows.content(tip, tip.button != nil) { _ in }, width = PanelWindows.noticeWidth(content)
            let strip = StatusStrip(content, kind: .notice, width: width)
            let view = Offscreen.host(strip)
            let isCut = strip.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }.contains { label in
                let whole = NSTextField(wrappingLabelWithString: label.stringValue)
                whole.font = label.font
                return whole.cell!.cellSize(forBounds: CGRect(x: 0, y: 0, width: label.frame.width, height: 10000)).height > label.frame.height + 1
            }
            // 放得下的仍照画板的 340，不跟着一起加宽。
            if isCut || tip == .noSound && width != 340 { found.append("\(tip) \(view.size)") }
        }
        return found
    }
    /// 底栏离左边至少 10、离右边至少 12。应用名长了主按钮只写「Insert」，放得下时写整句。
    private static func reviewFaults() -> [String] {
        var found: [String] = []
        for (target, hasAll) in [("TextEdit", true), ("Messages", true), ("Google Chrome", true), ("Visual Studio Code", true), ("", true), (nil, true), ("TextEdit", false)] as [(String?, Bool)] {
            let model = PanelModel(), review = PanelState.Review(text: "周四", note: .blocked(.needsPermission), target: target, canTranslate: hasAll, canRedo: true)
            model.state.review = review
            let view = Offscreen.host(ReviewView(model: model))
            let buttons = view.elements.filter { $0.role == .button }
            let row = buttons.filter { $0.label != "Discard" && $0.label != "Allow" }.map(\.frame)
            let primary = buttons.last { $0.label == review.primary }?.frame.width ?? 0
            let isBroken = view.size.width != ReviewView.width || row.contains { $0.minX < 9.5 || $0.maxX > ReviewView.width - 11.5 }
                || row.indices.contains { one in row.indices.contains { one < $0 && row[one].insetBy(dx: 0.5, dy: 0.5).intersects(row[$0]) } }
                || !hasAll && primary < 120   // 没有翻译按钮，短应用名的整句放得下
            if isBroken { found.append("\(target ?? "nil") \(buttons.map { "\($0.label) \($0.frame.minX)…\($0.frame.maxX)" })") }
        }
        return found
    }
    @Test("浮条、提示、结果面板每种状态都不截断") func english() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            let found = await MainActor.run {
                #expect(Wording.clock(0).text == "Listening…")   // 真的是英文，不是中文量出来的
                return Self.stripFaults() + Self.tipFaults() + Self.reviewFaults()
            }
            #expect(found == [])
        }
    }
}
