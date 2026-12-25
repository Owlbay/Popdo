import CoreGraphics
@testable import Selection
import Testing

@Suite struct 选区几何 {
    let limit = CGRect(x: 0, y: 0, width: 200, height: 100)
    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }

    @Test func 框选取整到像素边界_方向不限_超出即停() {
        #expect(Geometry.span(from: CGPoint(x: 10.4, y: 20.6), to: CGPoint(x: 30.5, y: 40.4), in: limit) == .init(rect: rect(10, 21, 21, 19), isStopped: false))
        #expect(Geometry.span(from: CGPoint(x: 30, y: 40), to: CGPoint(x: 10, y: 20), in: limit)?.rect == rect(10, 20, 20, 20))
        #expect(Geometry.span(from: CGPoint(x: 150, y: 50), to: CGPoint(x: 260, y: -9), in: limit) == .init(rect: rect(150, 0, 50, 50), isStopped: true))
        #expect(Geometry.span(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 5.2, y: 50), in: limit) == nil)
        // 指针最远只能到差一点点的地方，也要能选到最后一个像素。
        #expect(Geometry.span(from: .zero, to: CGPoint(x: 199.99, y: 99.99), in: limit) == .init(rect: limit, isStopped: false))
    }

    @Test func 八个方向拖边只动该动的边() {
        let start = rect(50, 40, 60, 30), by = CGPoint(x: 5, y: -7)
        let expected: [(Geometry.Edges, CGRect)] = [
            (.left, rect(55, 40, 55, 30)), (.right, rect(50, 40, 65, 30)), (.top, rect(50, 33, 60, 37)), (.bottom, rect(50, 40, 60, 23)),
            ([.left, .top], rect(55, 33, 55, 37)), ([.right, .top], rect(50, 33, 65, 37)),
            ([.left, .bottom], rect(55, 40, 55, 23)), ([.right, .bottom], rect(50, 40, 65, 23)),
        ]
        for (edges, result) in expected { #expect(Geometry.drag(start, .edges(edges), by: by, in: limit) == .init(rect: result, isStopped: false)) }
        #expect(Geometry.drag(start, .inside, by: by, in: limit).rect == rect(55, 33, 60, 30))
    }

    @Test func 拖过对边会翻转_至少留一个像素_到屏幕边缘停住() {
        let start = rect(50, 40, 60, 30)
        #expect(Geometry.drag(start, .edges(.left), by: CGPoint(x: 80, y: 0), in: limit).rect == rect(110, 40, 20, 30))
        #expect(Geometry.drag(start, .edges(.left), by: CGPoint(x: 60, y: 0), in: limit).rect == rect(110, 40, 1, 30))
        #expect(Geometry.drag(rect(150, 0, 50, 10), .edges(.left), by: CGPoint(x: 50, y: 0), in: limit).rect == rect(199, 0, 1, 10))
        #expect(Geometry.drag(start, .edges([.right, .bottom]), by: CGPoint(x: 900, y: 900), in: limit) == .init(rect: rect(50, 40, 150, 60), isStopped: true))
        #expect(Geometry.drag(start, .inside, by: CGPoint(x: -900, y: 900), in: limit) == .init(rect: rect(0, 70, 60, 30), isStopped: true))
    }

    @Test func 指针下的区域由小到大_最后是整扇窗口() {
        let window = rect(20, 10, 100, 60), point = CGPoint(x: 50, y: 30)
        func levels(_ elements: [CGRect]) -> [CGRect] { Geometry.levels(elements, at: point, in: window, limit: limit, least: 8) }
        #expect(levels([]) == [window])
        #expect(levels([rect(45, 25, 20, 10), rect(30, 20, 60, 30)]) == [rect(45, 25, 20, 10), rect(30, 20, 60, 30), window])
        // 不含指针的、太细的、重复的、比里层小的都不要；与窗口一样大的只算一次。
        #expect(levels([rect(90, 20, 20, 20), rect(20, 28, 100, 4), rect(40, 20, 30, 20), rect(40, 20, 30, 20), rect(48, 28, 9, 9), window]) == [rect(40, 20, 30, 20), window])
        // 滚动区的内容常伸出窗口，只取窗口里的部分；边取整到像素。
        #expect(levels([rect(40.4, -500, 30.2, 2000)]) == [rect(40, 10, 31, 60), window])
        // 窗口伸出屏幕，只取屏幕里的部分；完全在外就没有。
        #expect(Geometry.levels([], at: point, in: rect(-30, -10, 100, 60), limit: limit, least: 8) == [rect(0, 0, 70, 50)])
        #expect(Geometry.levels([], at: point, in: rect(300, 0, 50, 50), limit: limit, least: 8).isEmpty)
    }

    @Test func 键盘逐像素移动与调整() {
        let start = rect(50, 40, 60, 30)
        #expect(Geometry.move(start, 1, 0, in: limit) == .init(rect: rect(51, 40, 60, 30), isStopped: false))
        #expect(Geometry.move(rect(0, 0, 10, 10), -1, 0, in: limit) == .init(rect: rect(0, 0, 10, 10), isStopped: true))
        #expect(Geometry.resize(start, 0, -1, in: limit).rect == rect(50, 40, 60, 29))
        #expect(Geometry.resize(rect(5, 5, 1, 1), -10, -10, in: limit).rect == rect(5, 5, 1, 1))
        #expect(Geometry.resize(rect(150, 40, 50, 30), 1, 0, in: limit) == .init(rect: rect(150, 40, 50, 30), isStopped: true))
        #expect(Geometry.centered(in: rect(0, 0, 201, 101)) == rect(50, 25, 101, 51))
    }

    @Test func 感应边与角_很小的选区仍能整体移动() {
        let area = rect(50, 40, 60, 30)
        func grip(_ x: CGFloat, _ y: CGFloat) -> Geometry.Grip? { Geometry.grip(at: CGPoint(x: x, y: y), on: area, reach: 6) }
        #expect(grip(46, 38) == .edges([.left, .top]) && grip(113, 55) == .edges(.right) && grip(80, 71) == .edges(.bottom))
        #expect(grip(80, 55) == .inside && grip(40, 55) == nil)
        #expect(Geometry.grip(at: CGPoint(x: 54, y: 54), on: rect(50, 50, 8, 8), reach: 6) == .inside)
    }

    @Test func 工具栏避开选区且不出屏() {
        let screen = rect(0, 0, 800, 600), room = rect(10, 10, 780, 580), size = CGSize(width: 300, height: 44)
        // 下方放得下、贴右下角、贴底边、贴顶边且占满高度、四角
        let places = [rect(100, 100, 400, 200), rect(500, 300, 300, 300), rect(0, 0, 400, 600), rect(450, 0, 350, 600), rect(10, 10, 5, 5), rect(790, 590, 5, 5)]
        for place in places {
            let bar = Geometry.toolbar(size, beside: place, in: screen)
            #expect(room.contains(bar) && !bar.intersects(place), "\(place) → \(bar)")
        }
        #expect(room.contains(Geometry.toolbar(size, beside: screen, in: screen)))   // 整屏：只能压在里面，但仍完整可见
        #expect(Geometry.toolbar(CGSize(width: 900, height: 44), beside: places[0], in: screen).minX == 10)   // 比屏幕还宽时从左端露出
    }

    @Test func 工具栏离选区14点并左对齐_全屏模式在底部正中() {
        let screen = rect(0, 0, 800, 600), size = CGSize(width: 300, height: 44)
        #expect(Geometry.toolbar(size, beside: rect(100, 100, 400, 200), in: screen) == rect(100, 314, 300, 44))
        #expect(Geometry.toolbar(size, beside: rect(100, 300, 400, 260), in: screen) == rect(100, 242, 300, 44))   // 下方不够，换到上方
        #expect(Geometry.toolbar(size, beside: rect(2, 100, 400, 200), in: screen).minX == 10)
        #expect(Geometry.toolbar(size, beside: rect(700, 100, 50, 50), in: screen).maxX == 790)
        #expect(Geometry.toolbar(size, beside: rect(100, 100, 400, 432), in: screen) == rect(100, 546, 300, 44))   // 底下正好剩 10 点
        #expect(Geometry.toolbar(size, beside: rect(100, 100, 400, 433), in: screen) == rect(100, 42, 300, 44))
        #expect(Geometry.toolbar(size, in: screen) == rect(250, 538, 300, 44))
    }

    @Test func 窗口的名称牌_下方_内侧底部_点定后在上方() {
        let screen = rect(0, 0, 800, 600), size = CGSize(width: 100, height: 30), window = rect(200, 100, 300, 200)
        func name(_ window: CGRect, _ isPicked: Bool = false, _ taken: [CGRect] = []) -> CGRect { Geometry.name(size, of: window, isPicked: isPicked, avoiding: taken, in: screen) }
        #expect(name(window) == rect(300, 316, 100, 30))
        #expect(name(rect(200, 100, 300, 480)) == rect(300, 534, 100, 30))
        #expect(name(window, true) == rect(300, 54, 100, 30))
        #expect(name(rect(0, 100, 60, 100)).minX == 10)
        // 占满屏幕的窗口点定之后，内侧底部已是工具栏。
        let bar = Geometry.toolbar(CGSize(width: 780, height: 44), beside: screen, in: screen)
        #expect(name(screen, true, [bar]) == rect(350, 16, 100, 30))
    }

    @Test func 屏幕的名称牌在顶部_没选中的在正中且带按钮() {
        let screen = rect(0, 0, 800, 600)
        #expect(Geometry.name(CGSize(width: 100, height: 30), in: screen) == rect(350, 16, 100, 30))
        let (name, button) = Geometry.names(CGSize(width: 100, height: 30), over: CGSize(width: 76, height: 28), in: screen)
        #expect(name == rect(350, 265, 100, 30) && button == rect(362, 307, 76, 28))
    }

    @Test @MainActor func 标签_放大镜与提示互不遮挡() {
        let screen = rect(0, 0, 800, 600), area = rect(100, 0, 90, 540)
        let bar = Geometry.toolbar(CGSize(width: 80, height: 40), beside: area, in: screen)
        let label = Geometry.label(CGSize(width: 80, height: 20), beside: area, avoiding: [bar], in: screen)
        #expect(screen.contains(label) && !label.intersects(bar))
        for point in [CGPoint(x: 1, y: 1), CGPoint(x: 799, y: 1), CGPoint(x: 1, y: 599), CGPoint(x: 799, y: 599)] {
            let loupe = Geometry.loupe(Loupe.size, at: point, avoiding: [bar, label], in: screen)
            #expect(screen.contains(loupe) && !loupe.contains(point), "\(point)")
        }
        let taken = rect(420, 320, 80, 20)   // 右下方被标签占住，换一个方向
        #expect(!Geometry.loupe(Loupe.size, at: CGPoint(x: 400, y: 300), avoiding: [taken], in: screen).intersects(taken))
        let hint = CGSize(width: 200, height: 30)
        #expect(Geometry.hint(hint, avoiding: [], in: screen) == rect(300, 28, 200, 30))
        #expect(Geometry.hint(hint, avoiding: [rect(300, 0, 200, 100)], in: screen).minY > 500)
        // 能不盖住选区就不盖：尺寸在选区外，提示与放大镜让到没有选区的那一侧。
        let tall = rect(100, 0, 600, 400)
        #expect(Geometry.label(CGSize(width: 80, height: 26), beside: rect(100, 100, 300, 200), avoiding: [], in: screen) == rect(100, 62, 80, 26))
        #expect(!Geometry.label(CGSize(width: 80, height: 26), beside: tall, avoiding: [], in: screen).intersects(tall))
        #expect(!Geometry.hint(hint, avoiding: [], selection: tall, in: screen).intersects(tall))
        #expect(!Geometry.loupe(Loupe.size, at: CGPoint(x: 300, y: 300), avoiding: [], selection: rect(300, 300, 200, 200), in: screen).intersects(rect(300, 300, 200, 200)))
    }
}
