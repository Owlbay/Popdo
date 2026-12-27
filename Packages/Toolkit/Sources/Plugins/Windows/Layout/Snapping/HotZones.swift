import Contracts
import CoreGraphics
import Words

/// 屏幕的角和边，共十处。名字就是存进设置里的键。
enum HotZone: String, CaseIterable, Sendable {
    case topLeft, top, topRight, left, right, bottomLeft, bottomFirst, bottomCenter, bottomLast, bottomRight

    var title: String {
        switch self {
        case .topLeft: tr("左上角")
        case .top: tr("上边")
        case .topRight: tr("右上角")
        case .left: tr("左边")
        case .right: tr("右边")
        case .bottomLeft: tr("左下角")
        case .bottomFirst: tr("下边左段")
        case .bottomCenter: tr("下边中段")
        case .bottomLast: tr("下边右段")
        case .bottomRight: tr("右下角")
        }
    }
    /// 没改过时放到哪里。
    var standard: LayoutAction {
        switch self {
        case .topLeft: .topLeft
        case .top: .maximize
        case .topRight: .topRight
        case .left: .leftHalf
        case .right: .rightHalf
        case .bottomLeft: .bottomLeft
        case .bottomFirst: .firstThird
        case .bottomCenter: .centerThird
        case .bottomLast: .lastThird
        case .bottomRight: .bottomRight
        }
    }
    /// 底边分成的三段。
    var isBottomPart: Bool { [.bottomFirst, .bottomCenter, .bottomLast].contains(self) }
}

extension LayoutAction {
    /// 能不能设到角和边上：落点要拖着的时候就画得出来。还原、放大缩小要看窗口原来的样子，换屏不是一种摆法。
    var canSnap: Bool { ![.restore, .larger, .smaller, .previousDisplay, .nextDisplay].contains(self) }
}
extension LayoutSettings {
    private static let none = "none"
    /// 拖到那里放成什么；nil 是不吸附。存着的认不出来时按默认。
    func action(at zone: HotZone) -> LayoutAction? {
        guard let stored = zones[zone.rawValue] else { return zone.standard }
        if stored == Self.none { return nil }
        return LayoutAction(ActionID(stored)).flatMap { $0.canSnap ? $0 : nil } ?? zone.standard
    }
    /// 与默认一样就不存，以后调整默认表时跟着变。
    mutating func set(_ action: LayoutAction?, at zone: HotZone) {
        zones[zone.rawValue] = action == zone.standard ? nil : action?.id.rawValue ?? Self.none
    }
    mutating func set(_ mode: SnapMode) {
        snap = mode
        if mode != .off { lastSnap = mode }
    }
}
extension SnapModifier {
    var flag: KeyCombo.Modifiers {
        switch self {
        case .option: .option
        case .control: .control
        case .shift: .shift
        case .command: .command
        }
    }
}

struct SnapHit: Equatable, Sendable {
    var zone: HotZone, action: LayoutAction, display: Display
    /// 在接缝上时是哪条边：指针挡不住，要停一会儿才算（WIN-11）。
    var seam: HotZones.Edge?
}

/// 指针在不在热区里（WIN-09）。纯函数。
enum HotZones {
    enum Edge: Sendable { case left, right, top, bottom }
    /// 离屏幕边多近算碰到；角沿相邻的边伸出多长。
    static let reach: CGFloat = 8, corner: CGFloat = 48

    /// - Parameter isShared: 指针在的这一段边外面是不是紧挨着另一块屏。
    static func hit(_ point: CGPoint, in layout: DisplayLayout, settings: LayoutSettings, modifiers: KeyCombo.Modifiers,
                    isShared: (Edge, Display) -> Bool = { _, _ in false }) -> SnapHit? {
        switch settings.snap {
        case .off: return nil
        case .direct: break
        case .modifier: if !modifiers.contains(settings.snapModifier.flag) { return nil }
        }
        // 用整块屏而不是可用区：指针够得到菜单栏和程序坞下面的边。
        guard let display = layout.displays.first(where: { $0.frame.contains(point) }), let (zone, touched) = zone(at: point, in: display.frame),
              let action = settings.action(at: zone) else { return nil }
        // 碰到的边全是接缝才算接缝：角上只要有一条边在外沿，指针就停得住。
        let seam = touched.allSatisfy({ isShared($0, display) }) ? touched.first : nil
        return seam != nil && !settings.seamSnap ? nil : SnapHit(zone: zone, action: action, display: display, seam: seam)
    }
    /// 在哪一处，碰到了哪几条边。角先于边。
    static func zone(at point: CGPoint, in frame: CGRect) -> (zone: HotZone, touched: [Edge])? {
        let gaps: [(Edge, CGFloat)] = [(.left, point.x - frame.minX), (.right, frame.maxX - point.x), (.top, point.y - frame.minY), (.bottom, frame.maxY - point.y)]
        let touched = gaps.filter { $0.1 < reach }.map(\.0)
        guard let edge = touched.first else { return nil }
        let near = Set(gaps.filter { $0.1 < corner }.map(\.0))
        if near.isSuperset(of: [.left, .top]) { return (.topLeft, touched) }
        if near.isSuperset(of: [.right, .top]) { return (.topRight, touched) }
        if near.isSuperset(of: [.left, .bottom]) { return (.bottomLeft, touched) }
        if near.isSuperset(of: [.right, .bottom]) { return (.bottomRight, touched) }
        switch edge {
        case .left: return (.left, touched)
        case .right: return (.right, touched)
        case .top: return (.top, touched)
        case .bottom:
            let part = (point.x - frame.minX - corner) / (frame.width - 2 * corner) * 3
            return (part < 1 ? .bottomFirst : part < 2 ? .bottomCenter : .bottomLast, touched)
        }
    }
}
