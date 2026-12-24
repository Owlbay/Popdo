import AppKit
@testable import CaptureCommon
import Testing
import ToolkitTestSupport

/// 长图概览栏，尺寸照画板 LongDone：图 1360 × 5264，正文可见 508 点（1016 像素）。
@MainActor @Suite struct 长图概览栏 {
    private func bar(_ appearance: NSAppearance.Name = .aqua, size: CGSize = CGSize(width: 1360, height: 5264), visible: Range<CGFloat> = 2636..<3652) -> (LongOverview, Offscreen) {
        let view = LongOverview()
        view.imageSize = size; view.visible = visible
        view.thumbnail = TestImage.make(width: 240, height: 928)
        view.seams = [900, 1800]
        return (view, Offscreen.host(view, width: LongOverview.width, height: 508, appearance))
    }
    private func send(_ type: NSEvent.EventType, _ y: CGFloat, to view: LongOverview, in home: Offscreen) {
        let event = NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: 74, y: y), to: nil), modifierFlags: [], timestamp: 0, windowNumber: home.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        switch type { case .leftMouseDown: view.mouseDown(with: event); case .leftMouseDragged: view.mouseDragged(with: event); default: view.mouseUp(with: event) }
    }

    @Test func 缩略图与黄框的位置照画板() {
        let (view, _) = bar()
        #expect(view.thumbnailFrame == CGRect(x: 15, y: 22, width: 120, height: 464))
        #expect(view.visibleFrame.minX == 12 && view.visibleFrame.width == 126 && abs(view.visibleFrame.minY - 254.35) < 0.1 && abs(view.visibleFrame.height - 89.55) < 0.1)
    }
    @Test func 不太长的图宽不超过120_极长的图黄框仍看得见且不出图() {
        #expect(bar(size: CGSize(width: 1360, height: 3200)).0.thumbnailFrame.width == 120)
        let (view, _) = bar(size: CGSize(width: 1360, height: 65536), visible: 64520..<65536)
        #expect(view.thumbnailFrame.height == 464 && view.visibleFrame.height == 8 && view.visibleFrame.maxY == view.thumbnailFrame.maxY)
    }
    @Test func 点一下以那里为正中_拖动跟着走_不出图() {
        let (view, home) = bar()
        var tops: [CGFloat] = []
        view.onMove = { tops.append($0) }
        send(.leftMouseDown, 22 + 116, to: view, in: home)          // 四分之一处
        #expect(abs(tops[0] - (1316 - 508)) < 1)
        send(.leftMouseDragged, -50, to: view, in: home); #expect(tops[1] == 0)
        send(.leftMouseDragged, 600, to: view, in: home); #expect(abs(tops[2] - 4248) < 1)
        send(.leftMouseUp, 600, to: view, in: home)
        send(.leftMouseDragged, 200, to: view, in: home); #expect(tops.count == 3)
    }
    @Test func 按住黄框不跳_再拖按移动的距离走() {
        let (view, home) = bar()
        var tops: [CGFloat] = []
        view.onMove = { tops.append($0) }
        send(.leftMouseDown, view.visibleFrame.minY + 10, to: view, in: home); #expect(abs(tops[0] - 2636) < 0.5)
        send(.leftMouseDragged, view.visibleFrame.minY + 30, to: view, in: home); #expect(abs(tops[1] - 2636 - 20 * 5264 / 464) < 0.5)
    }
    @Test func 图比可视高度高过三倍才显示() {
        #expect(!LongOverview.isNeeded(imageHeight: 3000, visibleHeight: 1000) && LongOverview.isNeeded(imageHeight: 3001, visibleHeight: 1000))
    }
    @Test func 旁白念整张长图() {
        let (view, _) = bar()
        #expect(view.accessibilityLabel() == "整张长图" && view.accessibilityRole() == .image && view.isAccessibilityElement())
    }
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func 底色随外观_黄框与接缝都画出来(_ appearance: NSAppearance.Name) {
        let (view, home) = bar(appearance), image = home.image(), frame = view.visibleFrame
        func pixel(_ x: CGFloat, _ y: CGFloat) -> [UInt8] { TestImage.pixel(image, Int(x * 2), Int(y * 2)) }
        #expect(pixel(3, 3).prefix(3) == (appearance == .aqua ? [242, 242, 240] : [41, 41, 43]))
        #expect(pixel(frame.midX, frame.minY - 1).prefix(3) == [0xFF, 0xB5, 0x1F])
        #expect(pixel(141, 22 + 900 * 464 / 5264 + 0.75) != pixel(141, 40))
        #expect(pixel(20, 100).prefix(3) == [255, 0, 0] && pixel(130, 100).prefix(3) == [0, 0, 255])
    }
    @Test func 没有图时只有底色() {
        let view = LongOverview(), home = Offscreen.host(view, width: LongOverview.width, height: 300)
        #expect(view.thumbnailFrame == .zero && TestImage.pixel(home.image(), 150, 300).prefix(3) == [242, 242, 240])
    }
}
