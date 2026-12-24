import CoreGraphics
import Foundation
import Testing
@testable import WindowsLayout

func screen(_ visible: CGRect, frame: CGRect? = nil, uuid: String = "主屏") -> Display {
    Display(id: 1, uuid: uuid, frame: frame ?? CGRect(x: visible.minX, y: visible.minY - 30, width: visible.width, height: visible.height + 30), visible: visible)
}

@Suite struct 分区几何 {
    private let wide = CGRect(x: 0, y: 30, width: 1440, height: 870), tall = CGRect(x: 1440, y: -200, width: 1080, height: 1890)
    private func place(_ action: LayoutAction, in visible: CGRect, margin: Int = 0, gap: Int = 0, step: Int = 0, from current: CGRect = .init(x: 100, y: 100, width: 800, height: 600)) -> CGRect? {
        var settings = LayoutSettings(); settings.screenMargin = margin; settings.windowGap = gap
        return Geometry.target(for: action, current: current, on: screen(visible), settings: settings, step: step)
    }

    /// WIN-07 的例子：可用宽 1440，边距与中缝各 8，左右各 708。
    @Test func 边距与中缝各八点_左右各七百零八() {
        #expect(place(.leftHalf, in: wide, margin: 8, gap: 8) == CGRect(x: 8, y: 38, width: 708, height: 854))
        #expect(place(.rightHalf, in: wide, margin: 8, gap: 8) == CGRect(x: 724, y: 38, width: 708, height: 854))
    }
    @Test func 左上与左下两角() {
        #expect(place(.topLeft, in: wide) == CGRect(x: 0, y: 30, width: 720, height: 435))
        #expect(place(.bottomLeft, in: wide) == CGRect(x: 0, y: 465, width: 720, height: 435))
        #expect(place(.topLeft, in: wide, margin: 8, gap: 8) == CGRect(x: 8, y: 38, width: 708, height: 423))
        #expect(place(.bottomLeft, in: wide, margin: 8, gap: 8) == CGRect(x: 8, y: 469, width: 708, height: 423))
    }
    @Test func 奇数余量归末段() {
        #expect(Geometry.segments(1424, 3, gap: 8).map(\.length) == [469, 469, 470])
        #expect(Geometry.segments(1441, 2, gap: 0).map(\.length) == [720, 721])
        let odd = CGRect(x: 0, y: 0, width: 1441, height: 901)
        #expect(place(.bottomRight, in: odd) == CGRect(x: 720, y: 450, width: 721, height: 451))
    }
    /// 同一组分区拼起来正好铺满，相邻两块之间只差一条间距。
    @Test(arguments: [(0, 0), (8, 8), (13, 5)]) func 拼起来不重叠也不留缝(margin: Int, gap: Int) throws {
        for visible in [wide, tall, CGRect(x: -1279, y: 25, width: 1279, height: 775)] {
            let area = Geometry.area(of: visible, margin: margin), seam = CGFloat(gap)
            func rect(_ action: LayoutAction) throws -> CGRect { try #require(place(action, in: visible, margin: margin, gap: gap)) }
            let left = try rect(.leftHalf), right = try rect(.rightHalf), top = try rect(.topHalf), bottom = try rect(.bottomHalf)
            #expect(left.maxX + seam == right.minX && left.union(right) == area)
            #expect(top.maxY + seam == bottom.minY && top.union(bottom) == area)
            let (first, center, last) = (try rect(.firstThird), try rect(.centerThird), try rect(.lastThird)), isPortrait = visible.height > visible.width
            #expect(first.union(last) == area && (isPortrait ? first.maxY + seam == center.minY && center.maxY + seam == last.minY : first.maxX + seam == center.minX && center.maxX + seam == last.minX))
            // 三分之二含中间那条间距，与剩下的三分之一正好拼满。
            #expect(try rect(.firstTwoThirds) == first.union(center) && rect(.lastTwoThirds) == center.union(last))
            #expect(try rect(.topLeft).union(rect(.bottomRight)) == area && rect(.maximize) == area)
        }
    }
    @Test func 竖屏的三分是上中下() {
        #expect(place(.firstThird, in: tall) == CGRect(x: 1440, y: -200, width: 1080, height: 630))
        #expect(place(.lastTwoThirds, in: tall) == CGRect(x: 1440, y: 430, width: 1080, height: 1260))
        #expect(place(.leftHalf, in: tall) == CGRect(x: 1440, y: -200, width: 540, height: 1890))
        #expect(LayoutAction.firstThird.title(isPortrait: true) == "上三分之一" && LayoutAction.lastTwoThirds.title() == "右三分之二")
    }
    @Test func 连按在二分之一_三分之二_三分之一之间走_贴原侧() {
        #expect((0..<4).map { place(.rightHalf, in: wide, step: $0) } == [CGRect(x: 720, y: 30, width: 720, height: 870), CGRect(x: 480, y: 30, width: 960, height: 870),
                                                                         CGRect(x: 960, y: 30, width: 480, height: 870), CGRect(x: 720, y: 30, width: 720, height: 870)])
        #expect((0..<3).map { place(.topHalf, in: wide, step: $0)?.height } == [435, 580, 290])
        #expect((0..<3).map { place(.bottomHalf, in: wide, step: $0)?.maxY } == [900, 900, 900])
    }
    @Test func 居中不改大小_比屏幕大时标题栏仍够得着() {
        #expect(place(.center, in: wide) == CGRect(x: 320, y: 165, width: 800, height: 600))
        #expect(place(.center, in: wide, from: CGRect(x: 0, y: 0, width: 1600, height: 1000)) == CGRect(x: 0, y: 30, width: 1600, height: 1000))
        #expect(place(.maxHeight, in: wide, margin: 10) == CGRect(x: 100, y: 40, width: 800, height: 850))
    }
    @Test func 放大缩小以中心为准_有上下限_不出可用区() {
        #expect(place(.larger, in: wide, from: CGRect(x: 320, y: 165, width: 800, height: 600)) == CGRect(x: 284, y: 143, width: 872, height: 644))
        #expect(place(.smaller, in: wide, from: CGRect(x: 320, y: 165, width: 800, height: 600)) == CGRect(x: 356, y: 187, width: 728, height: 556))
        #expect(place(.larger, in: wide, from: CGRect(x: 0, y: 30, width: 800, height: 600)) == CGRect(x: 0, y: 30, width: 872, height: 644))
        #expect(place(.larger, in: wide, from: wide) == wide)
        #expect(place(.smaller, in: wide, from: CGRect(x: 500, y: 300, width: 370, height: 220))?.size == CGSize(width: 360, height: 218))
        #expect(place(.smaller, in: wide, from: CGRect(x: 500, y: 300, width: 300, height: 200))?.size == CGSize(width: 300, height: 200))
    }
    @Test func 间距上限由屏幕算出_小屏自动截断_不写回() {
        // 横屏 1440×870：三分每段至少 160 宽、二分每段至少 120 高。
        #expect(Geometry.limit(for: [wide], margin: 0, gap: 0) == (315, 480))
        #expect(Geometry.limit(for: [wide], margin: 8, gap: 8) == (311, 472))
        #expect(Geometry.limit(for: [wide, tall], margin: 0, gap: 0) == (315, 480) && Geometry.limit(for: [], margin: 0, gap: 0) == (0, 0))
        var settings = LayoutSettings(); settings.screenMargin = 500; settings.windowGap = 500
        let (margin, gap) = Geometry.spacing(settings, in: wide)
        #expect(margin == 315 && gap <= 500 && settings.screenMargin == 500)
        for action in LayoutAction.allCases where action.zone(isPortrait: false) != nil {
            let rect = Geometry.rect(action.zone(isPortrait: false)!, in: wide, margin: margin, gap: gap)
            #expect(rect.width >= 160 && rect.height >= 120, "\(action)")
        }
    }
    @Test func 认得出现在是哪个分区() throws {
        let display = screen(wide), settings = LayoutSettings()
        for action in LayoutAction.allCases { if let rect = place(action, in: wide), action.zone(isPortrait: false) != nil { #expect(Geometry.knownAction(of: rect, on: display, settings: settings) == action) } }
        #expect(Geometry.knownAction(of: CGRect(x: 0.4, y: 30, width: 720.3, height: 869.5), on: display, settings: settings) == .leftHalf)
        #expect(Geometry.knownAction(of: CGRect(x: 40, y: 60, width: 720, height: 600), on: display, settings: settings) == nil)
    }
    /// 不靠标题、不靠焦点：相交最大的屏；并列取指针所在的那块。
    @Test func 窗口算在相交最大的屏上() {
        let left = screen(wide, uuid: "左"), right = screen(CGRect(x: 1440, y: 30, width: 1440, height: 870), uuid: "右"), both = DisplayLayout(displays: [left, right])
        #expect(both.current(for: CGRect(x: 1200, y: 100, width: 800, height: 600), pointer: .zero)?.uuid == "右")
        #expect(both.current(for: CGRect(x: 1040, y: 100, width: 800, height: 600), pointer: CGPoint(x: 1500, y: 100))?.uuid == "右")
        #expect(both.current(for: CGRect(x: 1040, y: 100, width: 800, height: 600), pointer: CGPoint(x: 10, y: 100))?.uuid == "左")
        #expect(both.current(for: CGRect(x: 9000, y: 0, width: 10, height: 10), pointer: CGPoint(x: 1500, y: 100))?.uuid == "右")
        #expect(DisplayLayout(displays: []).current(for: wide, pointer: .zero) == nil)
    }
    @Test func 屏幕坐标换成左上原点() {
        #expect(Display.flipped(CGRect(x: 1440, y: -180, width: 1080, height: 1920), mainHeight: 900) == CGRect(x: 1440, y: -840, width: 1080, height: 1920))
        #expect(Display.flipped(CGRect(x: 0, y: 70, width: 1440, height: 800), mainHeight: 900) == CGRect(x: 0, y: 30, width: 1440, height: 800))
    }
}

@Suite struct 目标判断 {
    private let displays = DisplayLayout(displays: [screen(CGRect(x: 0, y: 30, width: 1440, height: 870))])
    private func verdict(_ change: (inout WindowTraits) -> Void) -> Targeting.Verdict {
        var traits = WindowTraits(role: "AXWindow", subrole: "AXStandardWindow", isFullScreen: false, frame: CGRect(x: 10, y: 40, width: 600, height: 400))
        change(&traits)
        return Targeting.inspect(traits, displays: displays)
    }
    @Test func 能动_固定大小_不让动() {
        #expect(verdict { _ in } == .movable && verdict { $0.canResize = false } == .sizeFixed && verdict { $0.canMove = false } == .immovable)
        #expect(verdict { $0.subrole = "AXDialog" } == .movable && verdict { $0.subrole = "AXUnknown" } == .movable && verdict { $0.subrole = nil } == .movable)
    }
    @Test func 不该动的一律当作没有窗口() {
        #expect(verdict { $0.role = "AXSheet" } == .notAWindow && verdict { $0.role = nil } == .notAWindow)
        for subrole in ["AXSystemDialog", "AXFloatingWindow", "AXSystemFloatingWindow"] { #expect(verdict { $0.subrole = subrole } == .notAWindow) }
        #expect(verdict { $0.isModal = true } == .notAWindow && verdict { $0.isMinimized = true } == .notAWindow && verdict { $0.isFullScreen = true } == .notAWindow)
    }
    @Test func 读不到全屏状态时按尺寸认() {
        let whole = CGRect(x: 0, y: 0, width: 1440, height: 900)
        #expect(verdict { $0.isFullScreen = nil; $0.frame = whole } == .notAWindow)
        #expect(verdict { $0.isFullScreen = false; $0.frame = whole } == .movable && verdict { $0.isFullScreen = nil } == .movable)
    }
}
