import CoreGraphics
import Testing
@testable import WindowsLayout

@Suite struct 屏幕次序与接缝 {
    private func display(_ name: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 1440, _ height: CGFloat = 900) -> Display {
        screen(CGRect(x: x, y: y + 30, width: width, height: height - 30), uuid: name)
    }
    private func order(_ displays: Display...) -> [String] { DisplayLayout(displays: displays).ordered.map(\.uuid) }

    @Test func 从左到右_同一列从上到下() {
        #expect(order(display("主", 0, 0), display("左", -1920, -100, 1920, 1080), display("右", 1440, 200)) == ["左", "主", "右"])
        #expect(order(display("主", 0, 0), display("上", 0, -900)) == ["上", "主"])
        // 上下叠放没对齐：宽屏在上，笔记本在下偏右或偏左，都算同一列。
        #expect(order(display("主", 0, 0), display("宽", -560, -1440, 2560, 1440)) == ["宽", "主"])
        #expect(order(display("主", 0, 0), display("宽", 100, -1440, 2560, 1440), display("右", 2660, 0)) == ["宽", "主", "右"])
        // 左边一列叠两块，右边一块。
        #expect(order(display("右", 1440, 0), display("下", 0, 0), display("上", 0, -900)) == ["上", "下", "右"])
    }
    @Test func 上一屏下一屏首尾相接_一块屏时没有() {
        let layout = DisplayLayout(displays: [display("主", 0, 0), display("右", 1440, 0), display("左", -1440, 0)]), all = layout.ordered
        #expect(all.map { layout.neighbor(of: $0, step: 1)?.uuid } == ["主", "右", "左"] && all.map { layout.neighbor(of: $0, step: -1)?.uuid } == ["右", "左", "主"])
        let single = display("主", 0, 0)
        #expect(DisplayLayout(displays: [single]).neighbor(of: single, step: 1) == nil && layout.neighbor(of: display("没有", 9, 9), step: 1) == nil)
        #expect(LayoutAction.allCases.filter { $0.displayStep != nil } == [.previousDisplay, .nextDisplay])
    }
    /// 高低不齐的两块屏：只有相贴的那一段是接缝，伸出去的部分指针挡得住。
    @Test func 接缝只算相贴的那一段() {
        let main = display("主", 0, 0), tall = Desk.tall, layout = DisplayLayout(displays: [main, tall])
        #expect(layout.seams(on: .right, of: main) == [0..<900] && layout.seams(on: .left, of: tall) == [0..<900])
        #expect(layout.seams(on: .left, of: main).isEmpty && layout.seams(on: .top, of: main).isEmpty && layout.seams(on: .right, of: tall).isEmpty)
        #expect(layout.isSeam(.left, of: tall, at: CGPoint(x: 1441, y: 450)) && !layout.isSeam(.left, of: tall, at: CGPoint(x: 1441, y: -100)) && !layout.isSeam(.left, of: tall, at: CGPoint(x: 1441, y: 900)))
    }
    @Test func 上下叠放与只碰到角() {
        let main = display("主", 0, 0), top = display("上", 200, -900), corner = display("角", 1440, 900)
        let layout = DisplayLayout(displays: [main, top, corner])
        #expect(layout.seams(on: .top, of: main) == [200..<1440] && layout.seams(on: .bottom, of: top) == [200..<1440])
        #expect(layout.isSeam(.top, of: main, at: CGPoint(x: 300, y: 2)) && !layout.isSeam(.top, of: main, at: CGPoint(x: 100, y: 2)))
        #expect(layout.seams(on: .right, of: main).isEmpty && layout.seams(on: .bottom, of: main).isEmpty)
    }
    /// 一条边外面贴着两块屏，中间空着的不算。
    @Test func 一条边可以有两段接缝() {
        let wide = display("宽", 0, 0, 3000, 900), layout = DisplayLayout(displays: [wide, display("左上", 0, -900, 1000, 900), display("右上", 1800, -900, 1200, 900)])
        #expect(layout.seams(on: .top, of: wide) == [0..<1000, 1800..<3000])
    }
}
