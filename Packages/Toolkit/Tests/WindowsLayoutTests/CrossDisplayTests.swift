import CoreGraphics
import Testing
@testable import WindowsLayout

@Suite struct 跨屏换算 {
    private let main = screen(CGRect(x: 0, y: 30, width: 1440, height: 800), frame: CGRect(x: 0, y: 0, width: 1440, height: 900)), tall = Desk.tall
    private func cross(_ rect: CGRect, back: Bool = false, margin: Int = 0, gap: Int = 0, canResize: Bool = true) -> CGRect {
        var settings = LayoutSettings(); settings.screenMargin = margin; settings.windowGap = gap
        return Geometry.crossed(rect, from: back ? tall : main, to: back ? main : tall, settings: settings, canResize: canResize)
    }

    /// 画板 WinScreens：左三分之一换到竖屏成了上三分之一，换回来又是左三分之一。
    @Test func 分区按目标屏的方向重算() {
        let left = CGRect(x: 0, y: 30, width: 480, height: 800), top = CGRect(x: 1440, y: -170, width: 1080, height: 630)
        #expect(cross(left) == top && cross(top, back: true) == left)
    }
    @Test(arguments: [(0, 0), (8, 8), (12, 5)]) func 每个分区都在新屏上重算_边距照算(margin: Int, gap: Int) throws {
        var settings = LayoutSettings(); settings.screenMargin = margin; settings.windowGap = gap
        for action in LayoutAction.allCases where action.zone(isPortrait: false) != nil {
            let here = try #require(Geometry.target(for: action, current: .zero, on: main, settings: settings)), there = try #require(Geometry.target(for: action, current: .zero, on: tall, settings: settings))
            #expect(cross(here, margin: margin, gap: gap) == there && cross(there, back: true, margin: margin, gap: gap) == here, "\(action)")
        }
    }
    /// 连按出来的上三分之二不是单独的动作，换屏后也要贴着上边。
    @Test func 连按出来的大小也认() {
        #expect(cross(CGRect(x: 0, y: 30, width: 1440, height: 532)) == CGRect(x: 1440, y: -170, width: 1080, height: 1260))
        #expect(cross(CGRect(x: 0, y: 562, width: 1440, height: 268)) == CGRect(x: 1440, y: 1090, width: 1080, height: 630))
    }
    /// 没摆在分区里：大小不变，中心的相对位置不变。
    @Test func 自由摆放的按相对位置搬() {
        // 中心在可用区的 1/4、1/2 处。
        #expect(cross(CGRect(x: 160, y: 280, width: 400, height: 300)) == CGRect(x: 1510, y: 625, width: 400, height: 300))
        // 贴着右下角的仍留在可用区里。
        #expect(cross(CGRect(x: 1040, y: 530, width: 400, height: 299)) == CGRect(x: 2120, y: 1215, width: 400, height: 299))
    }
    @Test func 比新屏大的截到放得下_不能改大小的只挪() {
        let wide = CGRect(x: 40, y: 100, width: 1300, height: 600)
        #expect(cross(wide) == CGRect(x: 1440, y: 404, width: 1080, height: 600))
        #expect(cross(wide, canResize: false) == CGRect(x: 1440, y: 404, width: 1300, height: 600))
        // 大小固定的正好占着左半屏，也不去改它。
        #expect(cross(CGRect(x: 0, y: 30, width: 720, height: 800), canResize: false).size == CGSize(width: 720, height: 800))
    }
    @Test func 部分在屏幕外的_换过去就全在里面() {
        for origin in [CGPoint(x: -300, y: 30), CGPoint(x: 1200, y: 700), CGPoint(x: 500, y: 850)] {
            let moved = cross(CGRect(origin: origin, size: CGSize(width: 600, height: 500)))
            #expect(tall.visible.contains(moved) && moved.size == CGSize(width: 600, height: 500), "\(origin)")
        }
    }
}
