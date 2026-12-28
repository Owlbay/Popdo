import AppKit
@testable import Look
import SwiftUI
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

    // MARK: 单行、占满的进度、贴在窗口里

    private func words(_ strip: StatusStrip) -> [NSTextField] { strip.subviews.compactMap { $0 as? NSTextField } }
    /// 文字框左右各带 2 点空，这里按字算。
    private func span(_ field: NSTextField) -> (left: CGFloat, right: CGFloat) { (field.frame.minX + 2, field.frame.maxX - 2) }

    @Test func 单行_次要文字跟在后面_可用等宽字() throws {
        var content = StatusStrip.Content(.done, "已复制", detail: "Permission denied (publickey)")
        content.isDetailCode = true
        let strip = StatusStrip(content, kind: .line), size = Offscreen.host(strip).size, text = words(strip)[0], detail = words(strip)[1]
        #expect(size.height == 40 && strip.layer?.cornerRadius == 11)
        #expect(span(text).left == 39 && span(detail).left == span(text).right + 10 && abs(size.width - span(detail).right - 14) < 0.01)   // 左 12、对勾 17、空 10；右 14
        #expect(detail.font?.isFixedPitch == true && detail.font?.pointSize == 13 && detail.textColor == .quiet && text.font == .systemFont(ofSize: 13, weight: .medium))
        #expect(abs(text.frame.minY + text.font!.ascender - detail.frame.minY - detail.font!.ascender) <= 0.5)                          // 基线对齐
        content.isDetailCode = false; strip.content = content
        #expect(detail.font == .systemFont(ofSize: 13))
        // 默认的两行照旧是 12 号普通字；要等宽也给。
        let two = StatusStrip(.init(.done, "已复制", detail: "a"), kind: .notice)
        #expect(words(two)[1].font == .systemFont(ofSize: 12))
    }
    @Test func 单行放不下就截次要文字_换行当空格_不长高() {
        let strip = StatusStrip(.init(.done, "已复制", detail: String(repeating: "第一行\n第二行\n", count: 40)), kind: .line), size = Offscreen.host(strip).size
        #expect(size.height == 40 && size.width <= 560 && size.width > 500)
        #expect(words(strip).allSatisfy { $0.maximumNumberOfLines == 1 && $0.frame.height < 20 })   // 允许两行就会折到看不见的第二行，末尾没有省略号
        #expect(!words(strip)[1].stringValue.contains("\n") && words(strip)[1].toolTip?.contains("\n") == true && span(words(strip)[1]).right <= size.width - 14)
        #expect(span(words(strip)[0]).right - span(words(strip)[0]).left == span(words(StatusStrip(.init(.done, "已复制"), kind: .line).laidOut)[0]).right - 39)   // 正文不让
    }
    @Test func 单行限了宽_放不下才折成两行_按钮完整() throws {
        let long = "Couldn’t Save: Can’t save here. Choose another folder."
        let strip = StatusStrip(.init(.failure, long, buttons: [.init("Save Elsewhere…", isPrimary: false) {}]), kind: .line), free = Offscreen.host(strip).size
        let button = try #require(buttons(strip).first), width = button.frame.width
        #expect(free.height == 40 && free.width > 440)
        strip.limit = 400
        let size = Offscreen.host(strip).size, text = words(strip)[0]
        #expect(size.width <= 400 && size.height == 56 && text.frame.height > 28)
        #expect(text.frame.height >= text.cell!.cellSize(forBounds: CGRect(x: 0, y: 0, width: text.frame.width, height: 10000)).height)
        #expect(button === buttons(strip).first && button.frame.width == width && button.frame.maxX == size.width - 6 && span(text).right <= button.frame.minX - 10)
        strip.limit = ceil(free.width)   // 拉宽了就回到一行
        #expect(Offscreen.host(strip).size == free)
        strip.limit = 400; strip.content = .init(.done, "Saved")
        #expect(Offscreen.host(strip).size.height == 40)
    }
    @Test(arguments: [600, 726, 2000]) func 限得比自己的上限还宽_长句照样折行不截掉(_ limit: CGFloat) {
        let strip = StatusStrip(.init(.failure, "Couldn’t Finish “Recognize Text in Area”: The area is too large. Select a smaller one.", buttons: [.init("Dismiss", symbol: "xmark") {}]), kind: .line)
        strip.limit = limit
        let size = Offscreen.host(strip).size, text = words(strip)[0]
        #expect(size.width <= 560 && size.height == 56)
        #expect(text.frame.height >= text.cell!.cellSize(forBounds: CGRect(x: 0, y: 0, width: text.frame.width, height: 10000)).height)
    }
    @Test func 没有标记时文字顶到头_不加粗() {
        let strip = StatusStrip(.init(.blank, "没有文字", buttons: [.init("重新选", isPrimary: false) {}]), kind: .line), size = Offscreen.host(strip).size
        #expect(span(words(strip)[0]).left == 12 && words(strip)[0].font == .systemFont(ofSize: 13))
        #expect(buttons(strip)[0].frame.minX == span(words(strip)[0]).right + 10 && buttons(strip)[0].frame.maxX == size.width - 6 && buttons(strip)[0].frame.height == 28)
        #expect(!strip.subviews.contains { $0 is NSImageView || $0 is NSProgressIndicator })
    }
    @Test func 进度条占满剩余宽度_文字靠右_走进度不重建也不念() throws {
        func content(_ done: Int) -> StatusStrip.Content { .init(.wideProgress(Double(done) / 12, symbol: "doc"), "\(done) / 12", buttons: [.init("取消", symbol: "xmark") {}]) }
        let strip = StatusStrip(content(3), width: 318), size = Offscreen.host(strip).size
        let bar = try #require(strip.subviews.compactMap { $0 as? NSProgressIndicator }.first), icon = try #require(strip.subviews.compactMap { $0 as? NSImageView }.first)
        let label = words(strip)[0], cross = buttons(strip)[0]
        #expect(size == CGSize(width: 318, height: 44) && icon.frame.minX == 14 && bar.frame.minX == icon.frame.maxX + 12)
        #expect(bar.frame.maxX + 12 == span(label).left && cross.frame.minX == span(label).right + 2 && cross.frame.maxX == 312 && bar.frame.width > 150)
        #expect(bar.doubleValue == 0.25 && bar.accessibilityLabel() == "进度")
        let narrow = StatusStrip(content(3)); _ = Offscreen.host(narrow)
        #expect(narrow.subviews.compactMap { $0 as? NSProgressIndicator }.first?.frame.width == 90)                                       // 不给宽度时有个最窄
        let bare = StatusStrip(.init(.wideProgress(0.5), "一半"), width: 200); _ = Offscreen.host(bare)
        #expect(bare.subviews.compactMap { $0 as? NSProgressIndicator }.first?.frame.minX == 14)

        var spoken: [String] = []
        let panel = PretendPanel(content: strip); strip.announce = { spoken.append($0) }
        panel.show(); spoken = []
        strip.content = content(9); strip.layoutSubtreeIfNeeded()
        #expect(bar.doubleValue == 0.75 && strip.subviews.contains { $0 === bar } && buttons(strip)[0] === cross && spoken.isEmpty)
        strip.content = .init(.done, "已复制"); #expect(!strip.subviews.contains { $0 is NSProgressIndicator } && spoken == ["已复制"])
    }
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func 贴在窗口里_卡片的底_没有阴影_默认的照旧(name: NSAppearance.Name) {
        let strip = StatusStrip(.init(.failure, "12 MB，服务上限 10 MB", buttons: [.init("用系统识别") {}]), kind: .inset, width: 420), size = Offscreen.host(strip, name).size
        #expect(size == CGSize(width: 420, height: 48) && strip.layer?.cornerRadius == 10 && span(words(strip)[0]).left == 40)
        #expect(buttons(strip)[0].frame.maxX == 410 && buttons(strip)[0].frame.height == 28)
        themed {
            func draw(_ strip: StatusStrip) -> (CGFloat, Float, CGColor?) { NSAppearance(named: name)!.performAsCurrentDrawingAppearance { strip.updateLayer() }; return (strip.layer!.borderWidth, strip.layer!.shadowOpacity, strip.layer!.backgroundColor) }
            var card: CGColor?; NSAppearance(named: name)!.performAsCurrentDrawingAppearance { card = NSColor.card.cgColor }
            strip.isSolid = false; #expect(draw(strip) == (0, 0, card))
            strip.isSolid = true; #expect(draw(strip) == (0, 0, card))                                                                     // 本来就是实的，不必加框
            let bar = StatusStrip(.init(.busy, "正在转写")); bar.isSolid = false; #expect(draw(bar).1 == 0.35 && draw(bar).2 != card)
        }
        themed(increasesContrast: true) { NSAppearance(named: name)!.performAsCurrentDrawingAppearance { strip.updateLayer() }; #expect(strip.layer?.borderWidth == 1) }
    }
    @Test func 另给了念的话就只念那一句() {
        var spoken: [String] = [], content = StatusStrip.Content(.done, "已复制", detail: "密码是 1234")
        content.spoken = "已复制 1 行"
        let strip = StatusStrip(content, kind: .line), panel = PretendPanel(content: strip)
        strip.announce = { spoken.append($0) }
        panel.show(); #expect(spoken == ["已复制 1 行"] && strip.accessibilityLabel() == "已复制 1 行")
        strip.content.detail = "密码是 5678 不念"; #expect(spoken.count == 1)
        strip.content.spoken = nil; #expect(spoken.last == "已复制，密码是 5678 不念" && strip.accessibilityLabel() == "已复制")
    }
}
extension StatusStrip {
    fileprivate var laidOut: StatusStrip { frame.size = intrinsicContentSize; layoutSubtreeIfNeeded(); return self }
}

@MainActor @Suite struct 离屏小工具 {
    @Test func 读得到旁白名_带格式的标题与写在按钮格子上的都算() throws {
        var pressed = ""
        let page = Offscreen.host(HStack { Menu("按住说话") { Button("别的") {} }; Button("开始") { pressed = "开始" } })
        #expect(page.labels.contains("按住说话") && page.labels.contains("开始"))
        #expect(page.labeled("按住") == nil)                                       // 整句相同才算
        try #require(page.labeled("开始")).press(); #expect(pressed == "开始")
        let bar = Offscreen.host(FloatingBar.row([FloatingBarButton("画笔", symbol: "pencil", key: "P") {}, FloatingBarButton("重新预览录制范围", title: "重新预览") {}]))
        #expect(bar.labels == ["画笔", "重新预览录制范围"])
        let plain = NSButton(title: "", target: nil, action: nil)
        plain.attributedTitle = NSAttributedString(string: "带格式", attributes: [.font: NSFont.systemFont(ofSize: 11)])
        #expect(Offscreen.host(FloatingBar.row([plain])).labels == ["带格式"])
    }
}
