import AppKit
import Contracts

/// 本服务唯一的全局监听：只收修饰键变化，不收按键（KEY-04）。`DependencyTests` 看着这个文件。
@MainActor enum ModifierMonitor {
    /// 前台是本应用时系统不送来。凭据结束即撤掉。
    /// - Returns: 系统不给装时为 nil。
    static func start(_ body: @escaping @MainActor (HeldModifiers, _ at: Double) -> Void) -> Subscription? {
        nonisolated(unsafe) let monitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { event in
            MainActor.assumeIsolated { body(HeldModifiers(event.modifierFlags), event.timestamp) }
        }
        return monitor == nil ? nil : Subscription { monitor.map(NSEvent.removeMonitor) }
    }
}
extension HeldModifiers {
    /// 大写锁定不算：它亮着不等于有人按着。
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.command) { insert(.command) }
        if !flags.isDisjoint(with: [.option, .control, .shift, .function]) { insert(.other) }
    }
}
