import AppKit
import Contracts

/// 正按着哪些修饰键。只分是不是 ⌘，别的是哪一个用不着知道。
struct HeldModifiers: OptionSet, Sendable {
    let rawValue: Int
    static let command = Self(rawValue: 1), other = Self(rawValue: 2)
}

/// 会碰到系统的几样，测试换成自己的。时刻都是开机后的秒数，与事件自己的时间同一个起点。
@MainActor protocol CommandHoldSystem {
    /// 装修饰键监听，每次变化给出变化后的样子与发生的时刻。凭据结束即撤掉；装不上为 nil。
    func watchModifiers(_ body: @escaping @MainActor (HeldModifiers, _ at: Double) -> Void) -> Subscription?
    /// 现在按着哪些。
    var held: HeldModifiers { get }
    /// 距上一次按键、点按或滚动过了多久。只有时间，不知道是哪个键。
    var secondsSinceInput: Double { get }
    var now: Double { get }
    /// 过这么久叫一次。凭据结束就不叫了。
    func after(_ seconds: Double, _ body: @escaping @MainActor () -> Void) -> Subscription
}

struct RealCommandHoldSystem: CommandHoldSystem {
    func watchModifiers(_ body: @escaping @MainActor (HeldModifiers, _ at: Double) -> Void) -> Subscription? { ModifierMonitor.start(body) }
    var held: HeldModifiers { HeldModifiers(NSEvent.ModifierFlags(rawValue: UInt(CGEventSource.flagsState(.combinedSessionState).rawValue))) }
    var secondsSinceInput: Double {
        let kinds: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        return kinds.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .infinity
    }
    var now: Double { ProcessInfo.processInfo.systemUptime }
    func after(_ seconds: Double, _ body: @escaping @MainActor () -> Void) -> Subscription {
        nonisolated(unsafe) let timer = Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated(body) }
        RunLoop.main.add(timer, forMode: .common)      // 菜单开着、正在拖动时也照走
        return Subscription { timer.invalidate() }
    }
}
