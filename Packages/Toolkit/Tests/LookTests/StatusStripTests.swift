import AppKit
@testable import Look
import Testing
@_spi(Appearance) import ToolkitTestSupport

@MainActor @Suite struct 状态条 {
    private func buttons(_ strip: StatusStrip) -> [FloatingBarButton] { strip.subviews.compactMap { $0 as? FloatingBarButton } }
    private func names(_ strip: StatusStrip) -> [String?] { buttons(strip).map { $0.cell?.accessibilityLabel() } }

    @Test func 高度与宽度照画板() {
        let close = StatusStrip.Button("关闭", symbol: "xmark") {}
        for (kind, plain, two, radius) in [(StatusStrip.Kind.bar, 44 as CGFloat, 46 as CGFloat, 12 as CGFloat), (.notice, 48, 60, 14)] {
            #expect(Offscreen.host(StatusStrip(.init(.busy, "正在转写", buttons: [close]), kind: kind)).size.height == plain)
            #expect(Offscreen.host(StatusStrip(.init(.failure, "没收到完整结果", detail: "服务可能已处理过", buttons: [close]), kind: kind)).size.height == two)
            #expect(StatusStrip(.init(.busy, ""), kind: kind).layer?.cornerRadius == radius)
        }
        #expect(Offscreen.host(StatusStrip(.init(.warning, "没有语音识别权限", buttons: [.init("去允许") {}, close]), kind: .notice, width: 340)).size == CGSize(width: 340, height: 48))
    }
    @Test func 不定宽时随内容_太长折成两行() {
        func size(_ text: String, _ width: CGFloat? = nil) -> CGSize { Offscreen.host(StatusStrip(.init(.warning, text), width: width)).size }
        #expect(size("窗口已关闭").width < size("窗口大小变了，已暂停").width)
        let long = size(String(repeating: "很长的原因", count: 40))
        #expect(long.width <= 560 && long.width > 500 && long.height > 44)
        #expect(size("窗口已关闭", 300).width == 300 && size(String(repeating: "很长的原因", count: 40), 300).height == long.height)
    }
    @Test func 四种开头() throws {
        func mark(_ lead: StatusStrip.Lead) throws -> NSView { try #require(StatusStrip(.init(lead, "字")).subviews.last) }
        let busy = try #require(try mark(.busy) as? NSProgressIndicator), bar = try #require(try mark(.progress(0.4)) as? NSProgressIndicator)
        #expect(busy.isIndeterminate && busy.style == .spinning)
        #expect(!bar.isIndeterminate && bar.style == .bar && bar.doubleValue == 0.4 && bar.accessibilityLabel() == "进度")
        for (lead, color) in [(StatusStrip.Lead.warning, NSColor.warning), (.failure, .failure), (.done, .success), (.symbol("mic.slash", .warning), .warning)] {
            let icon = try #require(try mark(lead) as? NSImageView)
            #expect(icon.contentTintColor == color && icon.image!.size.width > 0)
        }
    }
    @Test func 按钮有旁白名_最多三个_从左到右() {
        var pressed: [String] = []
        let strip = StatusStrip(.init(.warning, "窗口大小变了，已暂停", buttons: [
            .init("停止", isPrimary: false) { pressed.append("停止") }, .init("重新预览", name: "重新预览录制范围") { pressed.append("预览") },
            .init("关闭", symbol: "xmark") { pressed.append("关闭") }, .init("第四个") {}]))
        let desk = Offscreen.host(strip)
        #expect(names(strip) == ["停止", "重新预览录制范围", "关闭"])
        #expect(buttons(strip).map(\.title).prefix(2) == ["停止", "重新预览"] && buttons(strip)[2].toolTip == "关闭")
        let frames = buttons(strip).map(\.frame)
        #expect(frames[0].maxX + 8 == frames[1].minX && frames[1].maxX + 2 == frames[2].minX && frames[2].maxX == desk.size.width - 6)
        #expect(frames.map(\.height) == [32, 32, 32] && frames[2].width == 36)
        buttons(strip).forEach { $0.sendAction($0.action, to: $0.target) }
        #expect(pressed == ["停止", "预览", "关闭"])
        #expect(strip.accessibilityLabel() == "窗口大小变了，已暂停")
    }
    @Test func 就地更新_按钮没变就不重建_动作换成新的() throws {
        var pressed = ""
        let strip = StatusStrip(.init(.progress(0.1), "正在导出", buttons: [.init("取消") { pressed = "旧" }])), bar = strip.subviews.compactMap { $0 as? NSProgressIndicator }.first, button = buttons(strip)[0]
        strip.content = .init(.progress(0.6), "正在导出", buttons: [.init("取消") { pressed = "新" }])
        #expect(buttons(strip)[0] === button && strip.subviews.contains { $0 === bar } && bar?.doubleValue == 0.6)
        button.sendAction(button.action, to: button.target)
        #expect(pressed == "新")
        strip.content = .init(.failure, "没有保存", detail: "磁盘已满", buttons: [.init("重试") {}])
        #expect(names(strip) == ["重试"] && !strip.subviews.contains { $0 is NSProgressIndicator })
        strip.content.text = "没有保存：磁盘已满"; strip.content.detail = nil
        #expect(strip.accessibilityLabel() == "没有保存：磁盘已满")
    }
    @Test func 只在显示着时念_显示那一下念一次() {
        var spoken: [String] = []
        let strip = StatusStrip(.init(.busy, "正在转写")), panel = PretendPanel(content: strip)
        strip.announce = { spoken.append($0) }
        strip.content = .init(.done, "已复制"); #expect(spoken.isEmpty)
        panel.show(); #expect(spoken == ["已复制"])
        strip.content = .init(.failure, "没有保存", detail: "磁盘已满"); #expect(spoken == ["已复制", "没有保存，磁盘已满"])
        panel.show(); #expect(spoken.count == 2)
        panel.close()
        strip.content = .init(.busy, "正在转写"); #expect(spoken.count == 2)
    }
    @Test func 只有数字在变不念_换了话或开头照念() {
        var spoken: [String] = []
        let strip = StatusStrip(.init(.progress(0), "0 / 30 秒")), panel = PretendPanel(content: strip)
        strip.announce = { spoken.append($0) }
        panel.show(); spoken = []
        for second in 1...12 { strip.content = .init(.progress(Double(second) / 30), "\(second) / 30 秒") }
        #expect(spoken.isEmpty)
        strip.content = .init(.warning, "还剩 5 秒"); strip.content = .init(.warning, "还剩 4 秒")
        #expect(spoken == ["还剩 5 秒"])
        strip.content = .init(.failure, "还剩 3 秒"); #expect(spoken == ["还剩 5 秒", "还剩 3 秒"])
        strip.content.detail = "空间不足"; #expect(spoken.last == "还剩 3 秒，空间不足")
    }
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func 降低透明度或增强对比度时改实底(name: NSAppearance.Name) {
        let strip = StatusStrip(.init(.busy, "正在转写"))
        func alpha(_ isSolid: Bool) -> CGFloat {
            strip.isSolid = isSolid
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance { strip.updateLayer() }
            return strip.layer!.backgroundColor!.alpha
        }
        themed {
            #expect(alpha(false) < 1 && strip.layer?.borderWidth == 0)
            #expect(alpha(true) == 1 && strip.layer?.borderWidth == 1)
        }
    }
}
