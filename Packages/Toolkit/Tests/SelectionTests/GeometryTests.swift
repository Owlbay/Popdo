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
        let screen = rect(0, 0, 800, 600), size = CGSize(width: 300, height: 40)
        // 下方放得下、贴右下角、贴底边、贴顶边且占满高度、四角
        let places = [rect(100, 100, 400, 200), rect(500, 300, 300, 300), rect(0, 0, 400, 600), rect(450, 0, 350, 600), rect(10, 10, 5, 5), rect(790, 590, 5, 5)]
        for place in places {
            let bar = Geometry.toolbar(size, beside: place, in: screen)
            #expect(screen.contains(bar) && !bar.intersects(place), "\(place) → \(bar)")
        }
        let inside = Geometry.toolbar(size, beside: screen, in: screen)   // 整屏：只能压在里面，但仍完整可见
        #expect(screen.contains(inside) && inside.maxY < 600)
        #expect(Geometry.toolbar(CGSize(width: 900, height: 40), beside: places[0], in: screen).minX == 10)   // 比屏幕还宽时从左端露出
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
        #expect(Geometry.hint(CGSize(width: 200, height: 24), avoiding: [rect(300, 0, 200, 100)], in: screen).minY > 500)
    }
}
