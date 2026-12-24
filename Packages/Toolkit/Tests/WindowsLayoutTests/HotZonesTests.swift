import AppKit
import Contracts
import CoreGraphics
import Testing
@testable import WindowsLayout

@Suite struct 热区 {
    /// 主屏 1440×900，可用区从 30 点往下。
    private let main = screen(CGRect(x: 0, y: 30, width: 1440, height: 870))
    private func snapping(_ mode: SnapMode = .direct) -> LayoutSettings { var settings = LayoutSettings(); settings.set(mode); return settings }
    private func zone(_ x: CGFloat, _ y: CGFloat) -> HotZone? { HotZones.zone(at: CGPoint(x: x, y: y), in: main.frame)?.zone }

    @Test func 边是八点_角沿相邻边四十八点_角先于边() {
        #expect(zone(7.9, 450) == .left && zone(8, 450) == nil && zone(1432.1, 450) == .right && zone(1432, 450) == nil)
        #expect(zone(720, 0) == .top && zone(720, 8) == nil && zone(720, 899.5) == .bottomCenter && zone(720, 892) == nil)
        #expect(zone(0, 47.9) == .topLeft && zone(0, 48) == .left && zone(47.9, 0) == .topLeft && zone(48, 0) == .top)
        #expect(zone(1439.9, 47) == .topRight && zone(1393, 0) == .topRight && zone(1392, 0) == .top)
        #expect(zone(0, 853) == .bottomLeft && zone(40, 899.9) == .bottomLeft && zone(1439.9, 853) == .bottomRight && zone(1400, 899.9) == .bottomRight)
        // 离两条边都在 48 点内、却哪条也没碰到，不算。
        #expect(zone(20, 20) == nil)
    }
    /// 扣掉两个角后每段 448 点。
    @Test func 底边三段() {
        #expect(zone(48, 899) == .bottomFirst && zone(495, 899) == .bottomFirst && zone(496, 899) == .bottomCenter && zone(943, 899) == .bottomCenter && zone(944, 899) == .bottomLast && zone(1391, 899) == .bottomLast)
    }
    @Test func 默认放成什么() {
        let settings = snapping()
        #expect(HotZone.allCases.map { settings.action(at: $0) } == [.topLeft, .maximize, .topRight, .leftHalf, .rightHalf, .bottomLeft, .firstThird, .centerThird, .lastThird, .bottomRight])
        #expect(HotZone.allCases.map(\.title) == ["左上角", "上边", "右上角", "左边", "右边", "左下角", "下边左段", "下边中段", "下边右段", "右下角"])
    }
    @Test func 换成别的_不吸附_改回默认() {
        var settings = snapping()
        settings.set(.bottomHalf, at: .bottomCenter); settings.set(nil, at: .bottomRight)
        #expect(settings.zones == ["bottomCenter": "windows.bottomHalf", "bottomRight": "none"])
        let layout = DisplayLayout(displays: [main])
        #expect(HotZones.hit(CGPoint(x: 720, y: 899), in: layout, settings: settings, modifiers: [])?.action == .bottomHalf)
        #expect(HotZones.hit(CGPoint(x: 1439, y: 899), in: layout, settings: settings, modifiers: []) == nil)
        settings.set(.centerThird, at: .bottomCenter)
        #expect(settings.zones == ["bottomRight": "none"])
        // 认不出来的、不能用来吸附的，都按默认。
        settings.zones = ["left": "windows.以后的动作", "right": "windows.restore", "top": "别的"]
        #expect(settings.action(at: .left) == .leftHalf && settings.action(at: .right) == .rightHalf && settings.action(at: .top) == .maximize)
    }
    @Test func 能设成的布局都算得出落点() {
        for action in LayoutAction.allCases { #expect(!action.canSnap || Geometry.target(for: action, current: main.visible, on: main, settings: LayoutSettings()) != nil, "\(action)") }
        #expect(LayoutAction.allCases.filter { !$0.canSnap } == [.larger, .smaller, .restore, .previousDisplay, .nextDisplay])
    }
    @Test func 关着不算_按住按键的方式要按着那一个() {
        let layout = DisplayLayout(displays: [main]), edge = CGPoint(x: 0, y: 450)
        #expect(HotZones.hit(edge, in: layout, settings: snapping(.off), modifiers: [.option]) == nil)
        #expect(HotZones.hit(edge, in: layout, settings: snapping(), modifiers: [.command, .shift])?.zone == .left)
        var settings = snapping(.modifier)
        #expect(HotZones.hit(edge, in: layout, settings: settings, modifiers: []) == nil && HotZones.hit(edge, in: layout, settings: settings, modifiers: [.control]) == nil)
        #expect(HotZones.hit(edge, in: layout, settings: settings, modifiers: [.option, .shift])?.zone == .left)
        settings.snapModifier = .control
        #expect(HotZones.hit(edge, in: layout, settings: settings, modifiers: [.option]) == nil && HotZones.hit(edge, in: layout, settings: settings, modifiers: [.control])?.zone == .left)
    }
    /// 接缝的判断由多屏那张卡接上，这里只核对接上以后的规则。
    @Test func 接缝默认不吸附_打开才算_角上有一条外沿就算() {
        let layout = DisplayLayout(displays: [main]), seam: (HotZones.Edge, Display) -> Bool = { edge, _ in edge == .right }
        var settings = snapping()
        func hit(_ x: CGFloat, _ y: CGFloat) -> HotZone? { HotZones.hit(CGPoint(x: x, y: y), in: layout, settings: settings, modifiers: [], isShared: seam)?.zone }
        #expect(hit(1439, 450) == nil && hit(1439, 30) == nil && hit(1439, 0) == .topRight && hit(0, 450) == .left)
        settings.seamSnap = true
        #expect(hit(1439, 450) == .right)
    }
    @Test func 落在指针所在的屏() {
        let side = screen(CGRect(x: 1440, y: 30, width: 1000, height: 1400), uuid: "竖屏"), layout = DisplayLayout(displays: [main, side])
        let hit = HotZones.hit(CGPoint(x: 1600, y: 1429), in: layout, settings: snapping(), modifiers: [])
        #expect(hit?.display.uuid == "竖屏" && hit?.zone == .bottomFirst)
        #expect(HotZones.hit(CGPoint(x: -5, y: 450), in: layout, settings: snapping(), modifiers: []) == nil)
    }
}

@MainActor @Suite struct 真实监听的换算 {
    @Test func 修饰键与事件种类() throws {
        #expect(SystemPointer.modifiers([.option, .capsLock]) == [.option] && SystemPointer.modifiers([.command, .shift, .control]) == [.command, .shift, .control])
        func key(_ code: UInt16) throws -> NSEvent { try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)) }
        let escape = try key(0x35), letter = try key(0x00)
        #expect(SystemPointer.kind(of: escape) == .escape && SystemPointer.kind(of: letter) == nil)
        let mouse: [(NSEvent.EventType, PointerEvent.Kind?)] = [(.leftMouseDown, .pressed), (.leftMouseDragged, .dragged), (.leftMouseUp, .released), (.rightMouseDown, nil)]
        for (type, kind) in mouse {
            let event = try #require(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            #expect(SystemPointer.kind(of: event) == kind)
        }
    }
}
