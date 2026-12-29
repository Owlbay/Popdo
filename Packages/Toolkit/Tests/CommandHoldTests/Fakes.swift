@testable import CommandHold
import Contracts
import ToolkitTestSupport

/// 假的系统：时间由测试往前拨，不真等；谁装了监听、开着几个定时器都数得出来。
@MainActor final class FakeKeyboard: CommandHoldSystem {
    private struct Alarm { let id: Int, due: Double, seconds: Double, body: @MainActor () -> Void }
    private var alarms: [Alarm] = [], next = 0, listener: (@MainActor (HeldModifiers, Double) -> Void)?
    private var lastInput = 0.0
    private(set) var now = 100.0, installs = 0, monitors = 0
    /// 假：系统不给装。
    var allows = true
    /// 真的按着哪些。与监听送来的分开，才能模拟漏掉的变化。
    var held: HeldModifiers = []

    var secondsSinceInput: Double { now - lastInput }
    /// 开着的定时器各是多久的。
    var timers: [Double] { alarms.map(\.seconds) }

    func watchModifiers(_ body: @escaping @MainActor (HeldModifiers, _ at: Double) -> Void) -> Subscription? {
        guard allows else { return nil }
        installs += 1; monitors += 1; listener = body
        return Subscription { [weak self] in self?.monitors -= 1; self?.listener = nil }
    }
    func after(_ seconds: Double, _ body: @escaping @MainActor () -> Void) -> Subscription {
        next += 1
        let id = next
        alarms.append(Alarm(id: id, due: now + seconds, seconds: seconds, body: body))
        return Subscription { [weak self] in self?.alarms.removeAll { $0.id == id } }
    }

    /// 修饰键变成这样。
    /// - Parameter late: 事件晚了多久才送到。
    func hold(_ modifiers: HeldModifiers, late: Double = 0) {
        held = modifiers
        listener?(modifiers, now - late)
    }
    /// 按键、点按或滚动。
    func input() { lastInput = now }
    func pass(_ seconds: Double) {
        let end = now + seconds
        while let alarm = alarms.filter({ $0.due <= end }).min(by: { $0.due < $1.due }) {
            now = alarm.due
            alarms.removeAll { $0.id == alarm.id }
            alarm.body()
        }
        now = end
    }
}

@MainActor final class Rig {
    let keys = FakeKeyboard(), events = FakeSystemEvents(), trust = ChangeSignal()
    var isTrusted = true
    private(set) var heard: [CommandHold] = []
    private(set) lazy var center = CommandHoldCenter(system: keys, events: events, isTrusted: { [unowned self] in isTrusted }, trustChanges: { [trust] in trust })

    func watch() -> Subscription { center.watch { [unowned self] in heard.append($0) } }
    /// 只听系统事件与监听，定时器另看。
    var isListening: Bool { keys.monitors == 1 && events.observerCount == 1 }
    var isQuiet: Bool { keys.monitors == 0 && events.observerCount == 0 && keys.timers.isEmpty }
}
