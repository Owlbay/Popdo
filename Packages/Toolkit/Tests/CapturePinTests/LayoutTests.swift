import AppKit
@testable import CapturePin
import Contracts
import Testing
import ToolkitTestSupport

@Suite struct 贴图摆放 {
    let area = CGRect(x: 0, y: 0, width: 1000, height: 600)
    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }

    @Test func 第一张居中_之后并排_互不遮挡() {
        var shown: [CGRect] = []
        for _ in 0..<9 { shown.append(PinLayout.place(CGSize(width: 300, height: 180), in: area, beside: shown)) }
        #expect(shown[0] == rect(350, 210, 300, 180) && shown[1] == rect(662, 210, 300, 180))   // 顶边对齐，隔开一点
        for (i, a) in shown.enumerated() {
            #expect(area.contains(a))
            for b in shown.dropFirst(i + 1) { #expect(!a.intersects(b)) }
        }
    }
    @Test func 放不下时错开叠放_不出屏() {
        var shown: [CGRect] = []
        for _ in 0..<40 { shown.append(PinLayout.place(CGSize(width: 600, height: 400), in: area, beside: shown)) }
        #expect(shown.allSatisfy(area.contains) && zip(shown, shown.dropFirst()).allSatisfy { $0 != $1 })
    }
    @Test func 够得着就不动_够不着才收回最近的屏() {
        let other = rect(1000, 0, 800, 600)
        #expect(PinLayout.rescued(rect(-250, 100, 300, 200), in: [area]) == rect(-250, 100, 300, 200))   // 用户推出去大半
        #expect(PinLayout.rescued(rect(-250, 100, 300, 200), in: [area], share: 0.5) == rect(0, 100, 300, 200))   // 屏幕变化后不能只剩一条
        #expect(PinLayout.rescued(rect(1500, 100, 300, 200), in: [area, other]) == rect(1500, 100, 300, 200))
        #expect(PinLayout.rescued(rect(1500, 100, 300, 200), in: [area]) == rect(700, 100, 300, 200))
        #expect(PinLayout.rescued(rect(3000, 700, 2000, 600), in: [area]) == rect(0, 300, 1000, 300))   // 比剩下的屏还大，等比缩小
        #expect(PinLayout.rescued(rect(3000, 0, 10, 10), in: []) == rect(3000, 0, 10, 10))
        #expect(PinLayout.rescued(rect(990, 100, 10, 10), in: [area]) == rect(990, 100, 10, 10))   // 本来就很小
    }
    @Test func 选区像素换算到屏幕位置() {
        let screen = PinScreen(id: 1, scale: 2, frame: rect(100, 50, 1000, 600), visible: rect(100, 50, 1000, 570))
        #expect(PinLayout.frame(of: rect(200, 100, 400, 300), on: screen) == rect(200, 450, 200, 150))
    }
    @Test func 缩放时锚点不动() {
        let scaled = PinLayout.scaled(rect(100, 100, 200, 100), to: CGSize(width: 400, height: 200), around: CGPoint(x: 150, y: 125))
        #expect(scaled == rect(50, 75, 400, 200))
    }
}

@MainActor @Suite struct 文字排版 {
    let pair = [TextPage.Row(text: "The build failed because the token expired.", translation: "构建失败，因为令牌已过期。"), .init(text: "Retry later.", translation: "请稍后重试。")]

    @Test func 双语宽时并排_窄时上下() {
        let wide = TextPage(pair, width: TextPage.naturalWidth(pair)), narrow = TextPage(pair, width: 200)
        #expect(wide.isSideBySide && !narrow.isSideBySide && narrow.size.height > wide.size.height)
        #expect(!TextPage([.init(text: "只有原文")], width: 600).isSideBySide)
    }
    @Test func 短文字窗口就小_长文字到上限折行() {
        let short = TextPage.naturalWidth([.init(text: "好")]), long = [TextPage.Row(text: String(repeating: "很长的一段文字。", count: 60))]
        #expect(short < 80 && TextPage.naturalWidth(long) == 364)
        #expect(TextPage(long, width: 364).size.height > 200)
    }
    /// 不检查字形，只检查方向与留白：第一行有字、整页下半是空行，字应当在上面。
    @Test func 存成的图片_正立_浅色_两倍() throws {
        let ledger = Ledger(), page = TextPage([.init(text: "■■■■"), .init(text: ""), .init(text: ""), .init(text: "")], width: 100)
        let ref = try page.image(owner: ledger.host), image = try ref.cgImage()
        #expect(ref.scale == 2 && image.width == 200 && image.height == Int(page.size.height * 2))
        func dark(_ rows: Range<Int>) -> Int { rows.reduce(0) { sum, y in sum + stride(from: 0, to: 200, by: 2).count { TestImage.pixel(image, $0, y)[0] < 128 } } }
        #expect(dark(0..<image.height / 2) > 100 && dark(image.height / 2..<image.height) == 0)
        #expect(TestImage.pixel(image, 0, 0) == [255, 255, 255, 255] && TestImage.pixel(image, 199, image.height - 1) == [255, 255, 255, 255])
        ref.release()
        #expect(ledger.entries().isEmpty)
    }
    @Test func 太长的文字存图时明说() {
        let page = TextPage(Array(repeating: .init(text: "行"), count: 20_000), width: 364)
        #expect(throws: ActionError.failed(.image, "文字太长，存不成一张图片，请改用复制")) { _ = try page.image(owner: Ledger().host) }
    }
}
