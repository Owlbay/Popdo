@preconcurrency import ApplicationServices
import Foundation

// 会碰到系统的几样东西，各藏在一个协议后面，测试换成自己的。认应用的在 `ScrollApps.swift`，屏幕时钟在 `ScrollClocks.swift`。

/// 建拦截器。
protocol ScrollTaps: Sendable {
    /// 在滚动线程上调用，可能很慢。建成时就是启用的。
    /// - Parameter receive: 在它所加入的运行循环上调用。收到停用通知时没有事件。它返回真就把这一条吞掉。
    /// - Returns: 系统不给时为 nil。
    func make(_ receive: @escaping (CGEventType, CGEvent?) -> Bool) -> (any ScrollPort)?
}
/// 一个建成的拦截器。前四个每个只是一次系统调用，由会话的锁护着；后两个只在滚动线程上用。
/// 留着它就留着回调要用的东西，所以线程没退出就不能放手。
protocol ScrollPort: AnyObject, Sendable {
    func enable()
    var isEnabled: Bool { get }
    func disable()
    /// 失效。之后再也收不到事件，也不能再启用。
    func invalidate()
    func attach(to loop: CFRunLoop)
    func detach(from loop: CFRunLoop)
}
/// 系统对授权的答复。都不弹窗。
protocol ScrollTrust: Sendable {
    /// 与宿主的 `isGranted(.accessibility)` 同一个问法。只放行了部分应用时也为真。
    var isGranted: Bool { get }
    /// 是不是对全部应用。系统没有这一问时按「是」算。
    var coversEveryApp: Bool { get }
    /// 系统答不答「能投递」。刚授权时可能还是旧话，不能只信它，见 `ScrollPosting`。
    var canPost: Bool { get }
}
/// 把一个小步投给目标进程，或把探针投给自己。没有返回值：发不出去时系统也不说。
protocol ScrollPoster: Sendable {
    func post(_ event: CGEvent, to pid: Int32)
}
/// 滚动线程上的一次性定时器只等这两样，各用各的，到点按一件事算。
enum ScrollWait: Sendable {
    /// 等时钟来一帧。
    case frame
    /// 等探针绕回自己的拦截器。
    case echo
    static let seconds = 0.1
}
protocol ScrollAlarms: Sendable {
    func set(_ wait: ScrollWait, on thread: ScrollThread, _ body: @escaping () -> Void) -> any ScrollAlarm
}
protocol ScrollAlarm: AnyObject {
    /// 还没到点的，从现在起重新等。
    func push()
    func cancel()
}
/// 现在几点。这个服务里量时长只用它：休眠时停走的单调时钟，合盖几小时不会被当成卡了几小时。
protocol ScrollTime: Sendable {
    /// 纳秒。
    func now() -> UInt64
}

struct ScrollKit: Sendable {
    var taps: any ScrollTaps, trust: any ScrollTrust, time: any ScrollTime, apps: any ScrollApps
    var clocks: any ScrollClocks, poster: any ScrollPoster, alarms: any ScrollAlarms, markings: [ScrollWheel.Marking]
    var makeProbe: @Sendable () -> CGEvent? = ScrollWheel.makeProbe
    /// 隔多久核对一次、允许晚多久。nil 是不自己核对，由测试来叫。
    var pace: (every: DispatchTimeInterval, leeway: DispatchTimeInterval)?
    static let system = ScrollKit(taps: SystemTaps(), trust: SystemTrust(), time: SystemTime(), apps: SystemApps(),
                                  clocks: SystemClocks(), poster: SystemPoster(), alarms: SystemAlarms(), markings: ScrollWheel.markings, pace: (.seconds(2), .seconds(1)))
}

struct SystemTaps: ScrollTaps {
    func make(_ receive: @escaping (CGEventType, CGEvent?) -> Bool) -> (any ScrollPort)? {
        let context = SystemPort.Context(receive)
        // 装在「已定好给谁」之后的那一层，事件里才读得到目标进程；排在同层最后。
        let port = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
                                     eventsOfInterest: 1 << CGEventMask(CGEventType.scrollWheel.rawValue), callback: { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let context = Unmanaged<SystemPort.Context>.fromOpaque(info).takeUnretainedValue()
            // 停用通知不是真的事件，头文件说这时的 event 可能是空的，不碰它。
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { _ = context.receive(type, nil); return nil }
            return context.receive(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(context).toOpaque())
        return port.map { SystemPort($0, context) }
    }
}
/// `@unchecked`：端口的四种调用都在会话的锁里，`source` 只有滚动线程碰。
private final class SystemPort: ScrollPort, @unchecked Sendable {
    final class Context {
        let receive: (CGEventType, CGEvent?) -> Bool
        init(_ receive: @escaping (CGEventType, CGEvent?) -> Bool) { self.receive = receive }
    }
    private let port: CFMachPort, context: Context
    private var source: CFRunLoopSource?
    init(_ port: CFMachPort, _ context: Context) { self.port = port; self.context = context }

    func enable() { CGEvent.tapEnable(tap: port, enable: true) }
    var isEnabled: Bool { CGEvent.tapIsEnabled(tap: port) }
    func disable() { CGEvent.tapEnable(tap: port, enable: false) }
    func invalidate() { CFMachPortInvalidate(port) }
    func attach(to loop: CFRunLoop) {
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(loop, source, .commonModes)
    }
    func detach(from loop: CFRunLoop) {
        if let source { CFRunLoopRemoveSource(loop, source, .commonModes) }
        source = nil
    }
}
struct SystemTrust: ScrollTrust {
    var isGranted: Bool { AXIsProcessTrusted() }
    var coversEveryApp: Bool {
        guard #available(macOS 27.3, *) else { return true }
        return AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionTargetBundleIdentifier: kAXTrustedCheckTargetAllApplications] as CFDictionary)
    }
    var canPost: Bool { CGPreflightPostEventAccess() }
}
struct SystemPoster: ScrollPoster {
    func post(_ event: CGEvent, to pid: Int32) { event.postToPid(pid) }
}
struct SystemAlarms: ScrollAlarms {
    private final class Alarm: ScrollAlarm {
        let timer: CFRunLoopTimer?
        init(_ timer: CFRunLoopTimer?) { self.timer = timer }
        func push() { if let timer { CFRunLoopTimerSetNextFireDate(timer, CFAbsoluteTimeGetCurrent() + ScrollWait.seconds) } }
        func cancel() { if let timer { CFRunLoopTimerInvalidate(timer) } }
    }
    func set(_ wait: ScrollWait, on thread: ScrollThread, _ body: @escaping () -> Void) -> any ScrollAlarm { Alarm(thread.after(ScrollWait.seconds, body)) }
}
struct SystemTime: ScrollTime {
    func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
}
