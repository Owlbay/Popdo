import AppKit
import Contracts
@testable import Selection
import StillCapture
import Testing
import ToolkitTestSupport

/// 一张假桌子：屏幕、指针、时钟和其他应用的窗口都由测试摆布；选区界面是真的，只是很小。
@MainActor final class Desk {
    let capture = FakeStillCapture(), curtain = Curtain(), events = FakeSystemEvents(), ledger = Ledger()
    let owner: Owner
    var screens: [SelectionScreen]
    var pointer: CGPoint
    var closed: Set<CGWindowID> = []
    /// 问过多少次「它还在吗」。
    private(set) var checks = 0
    var live: ActionError?
    /// 各窗口里有哪些控件，由内到外。不管指针在哪都照样报，筛选归选区。
    var elements: [CGWindowID: [CGRect]] = [:]
    /// 问控件时停在这道闸上。
    var elementGate: Gate?
    private(set) var lookups = 0
    /// 倒计时每睡一次停在一道闸上，由测试放行。
    private(set) var ticks: [(length: Duration, gate: Gate)] = []
    /// 旁白念过的话。
    private(set) var said: [String] = []
    private(set) var center: SelectionCenter!

    /// 默认一块 2 倍屏，200×100 像素，画面就是 `TestImage`。
    init(_ screens: [SelectionScreen]? = nil, noticeTime: Duration = .seconds(60), isUnseen: Bool = false) {
        _ = NSApplication.shared
        owner = Owner(component: "test.shot", ledger: ledger)
        self.screens = screens ?? [Desk.screen()]
        let first = self.screens[0].frame
        pointer = CGPoint(x: first.midX, y: first.midY)
        center = SelectionCenter(capture: capture, curtain: curtain, events: events, liveSession: { [unowned self] in live },
                                 environment: SelectionEnvironment(
            screens: { [unowned self] in self.screens }, pointer: { [unowned self] in pointer },
            isCurrent: { [unowned self] in
                checks += 1
                return switch $0 {
                case .window(let window): !closed.contains(window.number)
                case .display(let display), .region(_, let display): self.screens.contains { $0.display == display }
                }
            },
            sleep: { [unowned self] in let gate = Gate(); ticks.append(($0, gate)); await gate.wait() },
            windowCheck: .milliseconds(5), noticeTime: noticeTime, isUnseen: isUnseen, announce: { [unowned self] in said.append($0) },
            elements: { [unowned self] _, window, _ in await look(into: window) }))
    }
    private func look(into window: ScreenTarget.Window) async -> [CGRect] {
        lookups += 1
        let found = elements[window.number] ?? []
        await elementGate?.wait()
        return found
    }
    static func screen(_ id: CGDirectDisplayID = 1, scale: CGFloat = 2, width: Int = 200, height: Int = 100, at origin: CGPoint = CGPoint(x: 60, y: 60)) -> SelectionScreen {
        SelectionScreen(display: .init(id: id, uuid: "屏\(id)", pixelWidth: width, pixelHeight: height, scale: scale),
                        frame: CGRect(origin: origin, size: CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale)))
    }
    static func window(_ number: CGWindowID, _ frame: CGRect) -> WindowCandidate { .init(window: .init(number: number, processID: 1), frame: frame) }

    func begin(_ mode: SelectionOptions.Mode = .region, delay: SelectionOptions.Delay = .none, confirmsOnRelease: Bool = false) async throws -> ActiveSelection {
        try await center.service(for: owner).begin(SelectionOptions(mode: mode, delay: delay, confirmsOnRelease: confirmsOnRelease)) as! ActiveSelection
    }
    /// 屏幕上还留着的选区与倒计时窗。
    var panels: [NSWindow] { NSApp.windows.filter { ($0 is OverlayPanel || $0 is CountdownPanel) && $0.isVisible } }
    var countdown: CountdownPanel? { panels.lazy.compactMap { $0 as? CountdownPanel }.first }
    /// 没有窗口、没有占用、没有拉着的幕布、没有监听。
    var isClean: Bool { panels.isEmpty && ledger.entries().isEmpty && !curtain.isDrawn && events.observerCount == 0 }
}

/// 用户的手。事件经窗口分发，与真实输入走同一条路；坐标是像素。
extension Stage {
    func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
        let scale = screen.display.scale
        panel.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: x / scale, y: screen.frame.height - y / scale), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
    }
    func hover(_ x: CGFloat, _ y: CGFloat) {
        view.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: x / screen.display.scale, y: screen.frame.height - y / screen.display.scale), modifierFlags: [], timestamp: 0,
                                                 windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
    }
    /// 普通滚轮一格，正数向上。
    func wheel(_ lines: Int32) {
        view.scrollWheel(with: NSEvent(cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)!)!)
    }
    func click(_ x: CGFloat, _ y: CGFloat) { mouse(.leftMouseDown, x, y); mouse(.leftMouseUp, x, y) }
    func drag(_ x: CGFloat, _ y: CGFloat, to endX: CGFloat, _ endY: CGFloat, release: Bool = true) {
        mouse(.leftMouseDown, x, y)
        mouse(.leftMouseDragged, (x + endX) / 2, (y + endY) / 2)
        mouse(.leftMouseDragged, endX, endY)
        if release { mouse(.leftMouseUp, endX, endY) }
    }
    func press(_ key: Key, _ modifiers: NSEvent.ModifierFlags = []) { panel.press(key, modifiers) }
}
enum Key: UInt16 { case escape = 53, enter = 36, space = 49, tab = 48, left = 123, right = 124, down = 125, up = 126 }
extension NSWindow {
    func press(_ key: Key, _ modifiers: NSEvent.ModifierFlags = []) {
        let text = switch key { case .escape: "\u{1b}"; case .enter: "\r"; case .space: " "; case .tab: "\t"; default: "" }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: windowNumber,
                                       context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: key.rawValue)!)
        }
    }
}
extension ActiveSelection {
    var stage: Stage { stages[0] }
    var region: CGRect? { if case .region(let rect, _)? = target { rect } else { nil } }
}
func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect { CGRect(x: x, y: y, width: width, height: height) }
