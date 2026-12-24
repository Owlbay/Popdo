import AppKit
@testable import Look
import SwiftUI
import Testing
import ToolkitTestSupport

/// 自以为显示了的面板，从不上屏。
final class PretendPanel: FloatingPanel {
    private var isShown = false
    override var isVisible: Bool { isShown }
    override func appear() { isShown = true }
    override func close() { isShown = false; super.close() }
}

/// 都不显示窗口。真实显示后的前台、键盘与截图结果要人在时另测。
@MainActor @Suite struct 浮动面板 {
    private func box(_ width: CGFloat = 200, _ height: CGFloat = 80) -> NSView { NSHostingView(rootView: Color.clear.frame(width: width, height: height)) }
    private func esc(_ panel: FloatingPanel) {
        panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                         characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!)
    }
    private func counting(_ style: FloatingPanel.Style) -> (FloatingPanel, () -> Int) {
        _ = NSApplication.shared
        final class Count { var value = 0 }
        let panel = FloatingPanel(content: box(), style: style), count = Count()
        panel.onClose = { count.value += 1 }
        return (panel, { count.value })
    }

    @Test func 默认不激活_不收键盘_不进截图() {
        let (panel, _) = counting(.init())
        #expect(panel.styleMask.contains(.nonactivatingPanel) && !panel.canBecomeKey && !panel.canBecomeMain)
        #expect(panel.sharingType == .none && panel.level == .floating && !panel.hidesOnDeactivate)
        #expect(!panel.isVisible)
    }
    @Test func 要收键盘时仍不激活_允许截图时可以改回来() {
        let (panel, _) = counting(.init(takesKeyboard: true))
        #expect(panel.styleMask.contains(.nonactivatingPanel) && panel.canBecomeKey && !panel.canBecomeMain)
        panel.style.hidesFromCapture = false
        #expect(panel.sharingType == .readOnly)
    }
    @Test func Esc与失去键盘各管各的() {
        for (escape, resign) in [(false, false), (true, false), (false, true), (true, true)] {
            let style = FloatingPanel.Style(takesKeyboard: true, closesOnEscape: escape, closesOnResign: resign)
            let (first, escaped) = counting(style), (second, resigned) = counting(style)
            first.cancelOperation(nil)
            #expect(escaped() == (escape ? 1 : 0))
            second.resignKey()
            #expect(resigned() == (resign ? 1 : 0))
        }
        let (panel, closed) = counting(.init(takesKeyboard: true, closesOnEscape: true))
        esc(panel)
        #expect(closed() == 1)
    }
    @Test func 正在组词时Esc先归输入法() throws {
        let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 60))
        let (panel, closed) = counting(.init(takesKeyboard: true, closesOnEscape: true))
        panel.contentView?.addSubview(text)
        try #require(panel.makeFirstResponder(text))
        text.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        panel.cancelOperation(nil); #expect(closed() == 0)
        text.unmarkText()
        panel.cancelOperation(nil); #expect(closed() == 1)
    }
    /// 真实关闭时系统会在关到一半时收走键盘。
    @Test func 关闭途中失去键盘_只算关一次() {
        final class Fussy: FloatingPanel { override func orderOut(_ sender: Any?) { super.orderOut(sender); resignKey() } }
        var count = 0
        let panel = Fussy(content: box(), style: .init(takesKeyboard: true, closesOnResign: true))
        panel.onClose = { count += 1 }
        panel.orderOut(nil); #expect(count == 1)
    }
    @Test func 每次打开只通知一次关闭_通知里再关也不重来() {
        var count = 0
        let panel = PretendPanel(content: box())
        panel.onClose = { [unowned panel] in count += 1; if count < 20 { panel.close() } }
        panel.show(); #expect(panel.isVisible)
        panel.close(); #expect(count == 1 && !panel.isVisible)
        panel.close(); #expect(count == 1)
        panel.show(); panel.close(); #expect(count == 2)
    }
    @Test func 关闭通知里可以重新打开() {
        var count = 0
        let panel = PretendPanel(content: box())
        panel.onClose = { [unowned panel] in count += 1; if count == 1 { panel.show() } }
        panel.show(); panel.close(); #expect(count == 1 && panel.isVisible)
        panel.close(); #expect(count == 2 && !panel.isVisible)
    }

    @Test func 内容自己是底板就不再垫一层_不是就垫上圆角() throws {
        let strip = StatusStrip(.init(.busy, "正在生成视频"))
        #expect(FloatingPanel(content: strip).contentView === strip)
        let panel = FloatingPanel(content: box(300, 120), style: .init(radius: 16)), plate = try #require(panel.contentView as? FloatingPlate)
        #expect(panel.frame.size == CGSize(width: 300, height: 120) && plate.layer?.cornerRadius == 16)
        plate.isSolid = false
        plate.updateLayer()   // 阴影交给窗口画，自己再画会在圆角外留下黑边
        #expect(plate.layer?.shadowOpacity == 0 && plate.layer?.borderWidth == 1 && plate.layer?.masksToBounds == true && panel.hasShadow)
        #expect(!panel.isOpaque && panel.backgroundColor == .clear)
    }
    @Test func 内容变了尺寸_照原规则重摆_拖走后左上角不动() {
        let strip = StatusStrip(.init(.busy, "正在转写"), kind: .notice, width: 340), panel = FloatingPanel(content: strip)
        panel.place { CGRect(x: 500 - $0.width / 2, y: 140, width: $0.width, height: $0.height) }
        #expect(panel.frame == CGRect(x: 330, y: 140, width: 340, height: 48))
        strip.content = .init(.failure, "没收到完整结果", detail: "服务可能已处理过")
        #expect(panel.frame == CGRect(x: 330, y: 140, width: 340, height: 60))   // 底边不动，向上长
        panel.setFrameOrigin(CGPoint(x: 40, y: 300))
        strip.content = .init(.busy, "正在转写")
        #expect(panel.frame == CGRect(x: 40, y: 312, width: 340, height: 48))
    }

    @MainActor @Observable final class Draft { var height: CGFloat = 80 }
    private struct DraftView: View { let draft: Draft; var body: some View { Color.clear.frame(width: 200, height: draft.height) } }
    /// SwiftUI 内容晚一拍才变大小，那时是 AppKit 自己改的窗口。
    @Test func SwiftUI内容自己变了尺寸_不用叫fit也照规则重摆_拖走后左上角不动() async {
        let draft = Draft(), panel = FloatingPanel(content: NSHostingView(rootView: DraftView(draft: draft)))
        panel.place { CGRect(x: 500, y: 140, width: $0.width, height: $0.height) }
        for height in [160, 240, 100.3, 80] as [CGFloat] {
            draft.height = height
            #expect(await eventually { abs(panel.frame.height - height) < 1 })
            #expect(panel.frame.origin == CGPoint(x: 500, y: 140), "\(height)")
            panel.fit(); #expect(panel.frame.origin == CGPoint(x: 500, y: 140), "\(height)")
        }
        panel.setFrameOrigin(CGPoint(x: 40, y: 300))
        draft.height = 160
        #expect(await eventually { panel.frame.height == 160 })
        #expect(panel.frame == CGRect(x: 40, y: 220, width: 200, height: 160))
        panel.fit(); #expect(panel.frame == CGRect(x: 40, y: 220, width: 200, height: 160))
        panel.place { CGRect(x: 500, y: 140, width: $0.width, height: $0.height) }   // 重新给了规则，又照它摆
        draft.height = 80
        #expect(await eventually { panel.frame == CGRect(x: 500, y: 140, width: 200, height: 80) })
    }
    @Test func 规则变了主意_fit时尺寸没变也重摆() {
        var bottom: CGFloat = 140
        let panel = FloatingPanel(content: box())
        panel.place { CGRect(x: 500, y: bottom, width: $0.width, height: $0.height) }
        bottom = 200; panel.fit()
        #expect(panel.frame == CGRect(x: 500, y: 200, width: 200, height: 80))
    }

    @Test(arguments: [
        ("下面放得下", CGRect(x: 200, y: 300, width: 600, height: 400), CGRect(x: 200, y: 242, width: 300, height: 44)),
        ("正好放得下", CGRect(x: 200, y: 118, width: 600, height: 400), CGRect(x: 200, y: 60, width: 300, height: 44)),
        ("差一点就贴内侧", CGRect(x: 200, y: 117, width: 600, height: 400), CGRect(x: 200, y: 131, width: 300, height: 44)),
        ("目标下缘伸出屏幕", CGRect(x: 200, y: -100, width: 600, height: 700), CGRect(x: 200, y: 64, width: 300, height: 44)),
        ("占满整屏", CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 10, y: 64, width: 300, height: 44)),
        ("靠右边缘", CGRect(x: 1300, y: 300, width: 140, height: 200), CGRect(x: 1130, y: 242, width: 300, height: 44)),
        ("左边伸出屏幕", CGRect(x: -200, y: 300, width: 600, height: 200), CGRect(x: 10, y: 242, width: 300, height: 44)),
        ("目标在菜单栏上面", CGRect(x: 200, y: 1200, width: 600, height: 200), CGRect(x: 200, y: 821, width: 300, height: 44)),
    ]) func 贴着目标摆(name: String, target: CGRect, expected: CGRect) {
        // 1440 × 900 的屏，菜单栏 25，程序坞 50
        #expect(FloatingPanel.below(target, size: CGSize(width: 300, height: 44), in: CGRect(x: 0, y: 50, width: 1440, height: 825)) == expected, "\(name)")
    }
    @Test func 贴着目标摆_副屏与别的间距() {
        let area = CGRect(x: -1920, y: 200, width: 1920, height: 1055)
        #expect(FloatingPanel.below(CGRect(x: -1500, y: 600, width: 800, height: 400), size: CGSize(width: 300, height: 44), gap: 20, in: area) == CGRect(x: -1500, y: 536, width: 300, height: 44))
        #expect(FloatingPanel.below(CGRect(x: 0, y: 0, width: 400, height: 400), size: CGSize(width: 500, height: 44), in: CGRect(x: 0, y: 0, width: 400, height: 400)).minX == 10)   // 比屏幕还宽，从左端露出
    }
    /// 期望值照搜索面板现有的摆法算出：顶边离上缘两成，长到最高时不出屏。
    @Test(arguments: [
        (CGSize(width: 680, height: 60), 466, CGRect(x: 0, y: 50, width: 1440, height: 825), CGRect(x: 380, y: 650, width: 680, height: 60)),
        (CGSize(width: 680, height: 466), 466, CGRect(x: 0, y: 50, width: 1440, height: 825), CGRect(x: 380, y: 244, width: 680, height: 466)),
        (CGSize(width: 680, height: 60), 466, CGRect(x: 0, y: 50, width: 800, height: 500), CGRect(x: 60, y: 456, width: 680, height: 60)),
        (CGSize(width: 720, height: 445), 0, CGRect(x: 1440, y: -200, width: 1921, height: 1000), CGRect(x: 2041, y: 155, width: 720, height: 445)),
        (CGSize(width: 720, height: 445), 0, CGRect(x: 0, y: 0, width: 1000, height: 460), CGRect(x: 140, y: 0, width: 720, height: 445)),
    ] as [(CGSize, CGFloat, CGRect, CGRect)]) func 与搜索面板同一处(size: CGSize, tallest: CGFloat, area: CGRect, expected: CGRect) {
        #expect(FloatingPanel.asPanel(size, tallest: tallest, in: area) == expected)
    }
}
