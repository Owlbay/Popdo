@preconcurrency import ApplicationServices
import Foundation

// 会碰到系统的几样东西，各藏在一个协议后面，测试换成自己的。认应用的那一样在 `ScrollApps.swift`。

/// 建拦截器。
protocol ScrollTaps: Sendable {
    /// 在滚动线程上调用，可能很慢。建成时就是启用的。
    /// - Parameter receive: 在它所加入的运行循环上调用。收到停用通知时没有事件。
    /// - Returns: 系统不给时为 nil。
    func make(_ receive: @escaping (CGEventType, CGEvent?) -> Void) -> (any ScrollPort)?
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
}
/// 现在几点。这个服务里量时长只用它：休眠时停走的单调时钟，合盖几小时不会被当成卡了几小时。
protocol ScrollTime: Sendable {
    /// 纳秒。
    func now() -> UInt64
}

struct ScrollKit: Sendable {
    var taps: any ScrollTaps, trust: any ScrollTrust, time: any ScrollTime, apps: any ScrollApps
    /// 隔多久核对一次、允许晚多久。nil 是不自己核对，由测试来叫。
    var pace: (every: DispatchTimeInterval, leeway: DispatchTimeInterval)?
    static let system = ScrollKit(taps: SystemTaps(), trust: SystemTrust(), time: SystemTime(), apps: SystemApps(), pace: (.seconds(2), .seconds(1)))
}

struct SystemTaps: ScrollTaps {
    func make(_ receive: @escaping (CGEventType, CGEvent?) -> Void) -> (any ScrollPort)? {
        let context = SystemPort.Context(receive)
        // 装在「已定好给谁」之后的那一层，事件里才读得到目标进程；排在同层最后。
        let port = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
                                     eventsOfInterest: 1 << CGEventMask(CGEventType.scrollWheel.rawValue), callback: { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let context = Unmanaged<SystemPort.Context>.fromOpaque(info).takeUnretainedValue()
            // 停用通知不是真的事件，头文件说这时的 event 可能是空的，不碰它。
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { context.receive(type, nil); return nil }
            context.receive(type, event)
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(context).toOpaque())
        return port.map { SystemPort($0, context) }
    }
}
/// `@unchecked`：端口的四种调用都在会话的锁里，`source` 只有滚动线程碰。
private final class SystemPort: ScrollPort, @unchecked Sendable {
    final class Context {
        let receive: (CGEventType, CGEvent?) -> Void
        init(_ receive: @escaping (CGEventType, CGEvent?) -> Void) { self.receive = receive }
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
}
struct SystemTime: ScrollTime {
    func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
}
