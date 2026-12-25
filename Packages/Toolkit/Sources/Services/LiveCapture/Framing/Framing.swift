import Contracts
import CoreGraphics
import MicrophoneAccess
import Words

/// 取景层与准备条的全部状态。界面照着它画，鼠标与按键换算成像素后交进来；自己不碰窗口，也不做要等的事。
@MainActor final class Framing {
    enum Stage: Equatable {
        /// 先说清楚再预览。
        case noting(String)
        case choosing
        /// 选定的窗口不在了。
        case lost
        case counting(left: Int, of: Int)
    }
    /// 要由准备流程处理的事。
    enum Request: Equatable {
        case start, skip, cancel
        case leave(String)
        /// 设备编号；nil 即关掉。
        case microphone(String?)
        /// 打开开关，用系统现在的那一个。
        case defaultMicrophone
    }
    let plan: LivePlan, screens: [LiveScreen]
    /// 任何一项变了都发，界面整个重读。
    let changes = ChangeSignal()
    var send: (Request) -> Void = { _ in }
    /// 选了别的取景方式或倒计时，记下来下次用。
    var remember: (LiveMode, LiveCountdown) -> Void = { _, _ in }

    private(set) var stage: Stage { didSet { changed(oldValue != stage) } }
    private(set) var mode: LiveMode
    private(set) var countdown: LiveCountdown
    var system = false { didSet { changed(oldValue != system) } }
    var microphone: MicrophoneDevice? { didSet { changed(oldValue != microphone) } }
    /// nil 即不显示麦克风按钮。
    let devices: (() -> [MicrophoneDevice])?
    /// 准备条在哪块屏上；全屏方式录的也是它。
    private(set) var active: Int
    private(set) var region: CGRect?
    private(set) var window: LiveWindow?, hovered: LiveWindow?
    /// 正在拖，准备条先藏起来，不挡着范围。
    var isDragging: Bool { drag != nil }

    private let environment: LiveEnvironment
    private var regionScreen = 0, windowScreen = 0, hoveredScreen = 0
    private var point: (at: CGPoint, screen: Int)?
    private enum Drag { case span(from: CGPoint, screen: Int, old: CGRect?), adjust(FramingGeometry.Grip, from: CGPoint, original: CGRect) }
    private var drag: Drag?

    init(plan: LivePlan, screens: [LiveScreen], mode: LiveMode, countdown: LiveCountdown, devices: (() -> [MicrophoneDevice])?, environment: LiveEnvironment) {
        self.plan = plan; self.screens = screens; self.mode = mode; self.countdown = countdown; self.devices = devices; self.environment = environment
        stage = plan.note.map(Stage.noting) ?? .choosing
        let pointer = environment.pointer()
        active = screens.firstIndex { $0.frame.contains(pointer) } ?? 0
        if let target = plan.target, let place = environment.place(target), let index = screens.firstIndex(where: { $0.display == place.screen.display }) {
            active = index
            switch target {
            case .display: self.mode = .display
            case .region(let rect, _): self.mode = .region; region = rect; regionScreen = index
            case .window(let wanted): self.mode = .window; window = LiveWindow(window: wanted, app: name(wanted, index), frame: place.rect); windowScreen = index
            }
        }
    }
    private func name(_ window: ScreenTarget.Window, _ screen: Int) -> String {
        environment.windows(screens[screen]).first { $0.window == window }?.app ?? LiveEnvironment.name(of: window)
    }
    private func changed(_ isChanged: Bool = true) { if isChanged { changes.send() } }

    // MARK: 选了什么

    var target: ScreenTarget? {
        switch mode {
        case .display: .display(screens[active].display)
        case .window: window.map { .window($0.window) }
        case .region: region.map { .region($0, on: screens[regionScreen].display) }
        }
    }
    /// 选定的范围与它所在的屏。
    var place: LivePlace? {
        switch mode {
        case .display: LivePlace(screen: screens[active], rect: screens[active].limit)
        case .window: window.map { LivePlace(screen: screens[windowScreen], rect: $0.frame) }
        case .region: region.map { LivePlace(screen: screens[regionScreen], rect: $0) }
        }
    }
    var geometry: LiveGeometry? { place.flatMap { FramingGeometry.output($0.rect.size, scale: $0.screen.display.scale, plan.frame) } }
    var refusal: String? { geometry.flatMap(plan.refusal) }
    var isReady: Bool { stage == .choosing && geometry != nil && refusal == nil }
    /// 这块屏上的选定范围，以及指向但还没选定的窗口。
    func chosen(on screen: Int) -> CGRect? { place.flatMap { $0.screen == screens[screen] ? $0.rect : nil } }
    func outline(on screen: Int) -> CGRect? { mode == .window && hoveredScreen == screen && hovered?.window != window?.window ? hovered?.frame : nil }
    /// 写出来的尺寸：去掉取偶多出来的一行一列，就是成片的内容大小；整块屏写它自己的。
    var size: String? {
        guard let rect = place?.rect else { return nil }
        let full = mode == .display ? nil : FramingGeometry.output(rect.size, scale: 1, LiveFrameSpec(fps: 1))
        return Self.text(full.map { CGSize(width: $0.width, height: $0.height) } ?? rect.size)
    }
    static func text(_ size: CGSize) -> String { "\(Int(size.width)) × \(Int(size.height))" }
    /// 系统声音录到的是谁的。
    var systemRange: String { mode == .window ? window?.app ?? tr("系统声音") : tr("全部应用") }
    var audio: LiveAudio { LiveAudio(system: system ? systemRange : nil, microphone: microphone?.name) }

    // MARK: 准备条

    func choose(_ mode: LiveMode) {
        guard plan.modes.contains(mode), stage == .choosing, mode != self.mode else { return }
        self.mode = mode; hovered = nil; drag = nil
        if let index = place.flatMap({ place in screens.firstIndex(of: place.screen) }) { active = index }
        refresh()
        remember(mode, countdown)
        changed()
    }
    func choose(screen index: Int) { if mode == .display, screens.indices.contains(index), index != active { active = index; changed() } }
    func choose(_ countdown: LiveCountdown) { if countdown != self.countdown { self.countdown = countdown; remember(mode, countdown); changed() } }
    /// 「预览」与「重新选」。
    func proceed() { if stage != .choosing { stage = .choosing } }
    func count(_ left: Int, of total: Int) { stage = .counting(left: left, of: total) }

    /// 目标可能挪了、变了大小或不在了。每隔一会儿叫一次。返回 false 即选定的窗口没了。
    @discardableResult func refresh() -> Bool {
        guard mode == .window else { return true }
        let all = screens.map(environment.windows)
        var isChanged = false
        if let old = window {
            let found = all.enumerated().compactMap { index, list in list.first { $0.window == old.window }.map { (index, $0) } }
            guard let (index, now) = found.first(where: { $0.0 == windowScreen }) ?? found.first else {
                window = nil; hovered = nil; stage = .lost
                return false
            }
            if now != old || index != windowScreen { window = now; windowScreen = index; isChanged = true }
        }
        let was = hovered
        hovered = drag == nil && stage == .choosing ? point.flatMap { point in all[point.screen].first { $0.frame.contains(point.at) } } : nil
        if let point { hoveredScreen = point.screen }
        changed(isChanged || was != hovered)
        return true
    }

    // MARK: 鼠标与键盘。坐标是那块屏的像素，左上原点。

    enum Cursor: Equatable { case arrow, cross, grip(FramingGeometry.Grip) }
    /// 贴着边多少像素内算抓住了边。
    private func reach(_ screen: Int) -> CGFloat { 6 * screens[screen].display.scale }
    private func grip(at point: CGPoint, on screen: Int) -> FramingGeometry.Grip? {
        guard mode == .region, let region, regionScreen == screen else { return nil }
        return FramingGeometry.grip(at: point, on: region, reach: reach(screen))
    }
    func cursor(on screen: Int) -> Cursor {
        guard stage == .choosing, mode != .display else { return .arrow }
        switch drag {
        case .span: return .cross
        case .adjust(let grip, _, _): return .grip(grip)
        case nil: return mode == .region ? point.flatMap { $0.screen == screen ? grip(at: $0.at, on: screen).map(Cursor.grip) : nil } ?? .cross : .arrow
        }
    }
    func moved(_ at: CGPoint, on screen: Int) { point = (at, screen); if mode == .window, stage == .choosing { refresh() } }
    func left() { point = nil; if hovered != nil { hovered = nil; changed() } }
    func pressed(_ at: CGPoint, on screen: Int) {
        point = (at, screen)
        guard stage == .choosing else { return }
        switch mode {
        case .display: break
        case .window:
            refresh()
            if let hovered { window = hovered; windowScreen = screen; active = screen; self.hovered = nil; changed() }
        case .region:
            if let region, let grip = grip(at: at, on: screen) { drag = .adjust(grip, from: at, original: region) }
            else { drag = .span(from: at, screen: screen, old: regionScreen == screen ? region : nil) }
        }
    }
    func dragged(_ at: CGPoint) {
        switch drag {
        case .span(let from, let screen, _):
            guard let rect = FramingGeometry.span(from: from, to: at, in: screens[screen].limit) else { return }
            region = rect; regionScreen = screen; active = screen
        case .adjust(let grip, let from, let original):
            region = FramingGeometry.drag(original, grip, by: CGPoint(x: at.x - from.x, y: at.y - from.y), in: screens[regionScreen].limit)
        case nil: return
        }
        changed()
    }
    func released() { if drag != nil { drag = nil; changed() } }
    /// 方向键：移动范围，或右下角跟着走。
    func nudge(_ dx: Int, _ dy: Int, resizes: Bool) {
        guard stage == .choosing, mode == .region, let region else { return }
        let limit = screens[regionScreen].limit
        self.region = resizes ? FramingGeometry.resize(region, CGFloat(dx), CGFloat(dy), in: limit) : FramingGeometry.move(region, CGFloat(dx), CGFloat(dy), in: limit)
        changed()
        if let size { environment.announce(size) }
    }
    /// 空格：从正中新建一个范围，或选最前面的窗口。只用键盘也要能选。
    func pick() {
        guard stage == .choosing else { return }
        switch mode {
        case .display: break
        case .region: if region == nil { region = FramingGeometry.centered(in: screens[active].limit); regionScreen = active }
        case .window: if let next = hovered ?? environment.windows(screens[active]).first { window = next; windowScreen = hovered == nil ? active : hoveredScreen; active = windowScreen; hovered = nil }
        }
        changed()
        if let size { environment.announce(size) }
    }
    func announce(_ text: String) { environment.announce(text) }
}
