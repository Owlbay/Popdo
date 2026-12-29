import AppKit
@testable import CommandHold
import Contracts
import Testing
import ToolkitTestSupport

/// 规格第 8 节的状态图，一条线一个用例。
@MainActor @Suite struct 长按的状态 {
    let rig = Rig()
    var keys: FakeKeyboard { rig.keys }

    @Test func 空闲到计时_只按下命令键() {
        let token = rig.watch(); defer { token.cancel() }
        keys.hold(.command)
        #expect(keys.timers == [0.8] && rig.heard.isEmpty)
    }
    @Test func 按下别的修饰键不计时() {
        let token = rig.watch(); defer { token.cancel() }
        for held in [HeldModifiers.other, [.command, .other], .other, []] { keys.hold(held); #expect(keys.timers.isEmpty) }
        keys.pass(5)
        #expect(rig.heard.isEmpty)
    }
    /// ⇧⌘Z 之后先松 ⇧、多按了一会儿 ⌘。
    @Test func 组合里剩下的命令键不算刚按下() {
        let token = rig.watch(); defer { token.cancel() }
        for held in [HeldModifiers.other, [.command, .other], .command] { keys.hold(held) }
        #expect(keys.timers.isEmpty)
        keys.pass(5)
        #expect(rig.heard.isEmpty)
        keys.hold([]); keys.hold(.command)
        #expect(keys.timers == [0.8])
    }
    @Test func 计时到空闲_松开() {
        let token = rig.watch(); defer { token.cancel() }
        keys.hold(.command); keys.pass(0.7); keys.hold([])
        #expect(keys.timers.isEmpty)
        keys.pass(5)
        #expect(rig.heard.isEmpty)
    }
    @Test func 计时到空闲_又按了别的修饰键() {
        let token = rig.watch(); defer { token.cancel() }
        keys.hold(.command); keys.pass(0.4); keys.hold([.command, .other])
        #expect(keys.timers.isEmpty)
        keys.hold(.command)          // 松开那个也不重新计
        keys.pass(5)
        #expect(rig.heard.isEmpty && keys.timers.isEmpty)
    }
    /// 慢悠悠的 ⌘C、⌘Tab、⌘ 加点按。
    @Test func 计时到空闲_期间有过输入() {
        let token = rig.watch(); defer { token.cancel() }
        keys.hold(.command); keys.pass(0.3); keys.input(); keys.pass(5)
        #expect(rig.heard.isEmpty && keys.timers.isEmpty)
        keys.hold([]); keys.hold(.command); keys.pass(1)      // 下一次照常
        #expect(rig.heard == [.began])
    }
    /// 刚打完字就按住 ⌘。
    @Test func 按下之前的输入不算() {
        let token = rig.watch(); defer { token.cancel() }
        keys.input(); keys.pass(0.05); keys.hold(.command); keys.pass(0.8)
        #expect(rig.heard == [.began])
    }
    /// 主线程忙，事件晚到了；按下的时刻以事件自己的为准，中间按过的键才数得到。
    @Test func 事件晚到时按它自己的时刻算() {
        let token = rig.watch(); defer { token.cancel() }
        keys.pass(1); keys.input(); keys.pass(0.1); keys.hold(.command, late: 0.2); keys.pass(5)
        #expect(rig.heard.isEmpty)
    }
    @Test func 计时到显示_满时长仍只按着命令键() {
        let token = rig.watch(); defer { token.cancel() }
        keys.hold(.command); keys.pass(0.79)
        #expect(rig.heard.isEmpty)
        keys.pass(0.02)
        #expect(rig.heard == [.began] && keys.timers == [0.5])
    }
    /// 密码框挡住了松开或又按下的修饰键，到点时再问一次系统。
    @Test(arguments: [HeldModifiers([]), [.command, .other]]) func 到点时其实不是只按着命令键(_ held: HeldModifiers) {
        let token = rig.watch(); defer { token.cancel() }
        keys.hold(.command); keys.held = held; keys.pass(5)
        #expect(rig.heard.isEmpty && keys.timers.isEmpty)
    }
    @Test func 显示到空闲_松开() {
        let token = rig.watch(); defer { token.cancel() }
        keys.hold(.command); keys.pass(1); keys.hold([])
        #expect(rig.heard == [.began, .ended] && keys.timers.isEmpty)
        keys.pass(5)
        #expect(rig.heard == [.began, .ended])
    }
    @Test func 显示后按键或加按修饰键不收起() {
        let token = rig.watch(); defer { token.cancel() }
        keys.hold(.command); keys.pass(1); keys.input(); keys.hold([.command, .other]); keys.pass(3)
        #expect(rig.heard == [.began] && keys.timers == [0.5])
        keys.hold(.other)
        #expect(rig.heard == [.began, .ended])
    }
    @Test func 显示到空闲_漏掉松开时靠核对() {
        let token = rig.watch(); defer { token.cancel() }
        keys.hold(.command); keys.pass(2)
        #expect(rig.heard == [.began] && keys.timers == [0.5])
        keys.held = []; keys.pass(0.5)
        #expect(rig.heard == [.began, .ended] && keys.timers.isEmpty)
        keys.hold(.command); keys.pass(1)     // 漏掉的那次松开不耽误下一次
        #expect(rig.heard == [.began, .ended, .began])
    }
    @Test(arguments: [SystemEvent.locked, .willSleep]) func 显示到空闲_锁屏与休眠(_ event: SystemEvent) {
        let token = rig.watch(); defer { token.cancel() }
        keys.hold(.command); keys.pass(1); rig.events.send(event)
        #expect(rig.heard == [.began, .ended] && keys.timers.isEmpty && rig.isListening)
        keys.pass(5)
        #expect(rig.heard == [.began, .ended])
    }
    @Test(arguments: [SystemEvent.locked, .willSleep]) func 计时时锁屏与休眠也作罢(_ event: SystemEvent) {
        let token = rig.watch(); defer { token.cancel() }
        keys.hold(.command); rig.events.send(event)
        #expect(keys.timers.isEmpty)
        keys.pass(5)
        #expect(rig.heard.isEmpty)
    }
    @Test(arguments: [SystemEvent.unlocked, .didWake, .displaysChanged]) func 别的系统事件不收起(_ event: SystemEvent) {
        let token = rig.watch(); defer { token.cancel() }
        keys.hold(.command); keys.pass(1); rig.events.send(event)
        #expect(rig.heard == [.began])
    }
    @Test func 显示到空闲_撤销订阅() {
        let token = rig.watch()
        keys.hold(.command); keys.pass(1); token.cancel()
        #expect(rig.heard == [.began, .ended] && rig.isQuiet)
        token.cancel()
        #expect(rig.heard == [.began, .ended])
    }
}

@MainActor @Suite struct 长按的订阅与权限 {
    let rig = Rig()
    var keys: FakeKeyboard { rig.keys }

    @Test func 没有订阅时什么都不装() {
        _ = rig.center
        rig.trust.send(); keys.hold(.command); keys.pass(5)
        #expect(keys.installs == 0 && rig.isQuiet)
    }
    @Test func 有人订阅才装_最后一个走了才撤() {
        let first = rig.watch(), second = rig.watch()
        #expect(keys.installs == 1 && rig.isListening && keys.timers.isEmpty)
        first.cancel()
        #expect(rig.isListening)
        second.cancel()
        #expect(rig.isQuiet)
        let third = rig.watch()
        #expect(keys.installs == 2 && rig.isListening)
        third.cancel()
        #expect(rig.isQuiet)
    }
    @Test func 计时时撤销就停下定时器() {
        let token = rig.watch()
        keys.hold(.command); token.cancel()
        #expect(rig.isQuiet && rig.heard.isEmpty)
    }
    /// 各自成对：中途来的等下一次，中途走的当场补。
    @Test func 每个订阅者都成对() {
        var early: [CommandHold] = [], late: [CommandHold] = []
        let first = rig.watch(), second = rig.center.watch { early.append($0) }
        keys.hold(.command); keys.pass(1)
        let third = rig.center.watch { late.append($0) }
        second.cancel()
        #expect(rig.heard == [.began] && early == [.began, .ended] && late.isEmpty && rig.isListening)
        keys.hold([])
        #expect(rig.heard == [.began, .ended] && early.count == 2 && late.isEmpty)
        keys.hold(.command); keys.pass(1); keys.hold([])
        #expect(rig.heard.count == 4 && early.count == 2 && late == [.began, .ended])
        first.cancel(); third.cancel()
        #expect(rig.isQuiet)
    }
    /// 收到开始就当场撤销，后面的订阅者不受影响，也不多不少。
    @Test func 在回调里撤销() {
        var token: Subscription?, own: [CommandHold] = []
        token = rig.center.watch { own.append($0); if $0 == .began { token?.cancel() } }
        let other = rig.watch()
        keys.hold(.command); keys.pass(1)
        #expect(own == [.began, .ended] && rig.heard == [.began])
        other.cancel()
        #expect(rig.heard == [.began, .ended] && rig.isQuiet)
    }
    @Test func 在回调里全部撤销() {
        var tokens: [Subscription] = []
        tokens.append(rig.center.watch { if $0 == .began { tokens.forEach { $0.cancel() } } })
        tokens.append(rig.watch())
        keys.hold(.command); keys.pass(1)
        #expect(rig.heard.isEmpty && rig.isQuiet)      // 还没收到开始，就不该有结束
    }
    @Test func 没有权限时不装_授权后自动装上() {
        rig.isTrusted = false
        let token = rig.watch()
        rig.trust.send()
        #expect(keys.installs == 0 && rig.isQuiet)
        rig.isTrusted = true
        rig.trust.send(); rig.trust.send()
        #expect(keys.installs == 1 && rig.isListening)
        keys.hold(.command); keys.pass(1)
        #expect(rig.heard == [.began])
        token.cancel()
        #expect(rig.isQuiet)
    }
    @Test func 权限被收回时补一个结束_再给就再装() {
        let token = rig.watch(); defer { token.cancel() }
        keys.hold(.command); keys.pass(1)
        rig.isTrusted = false; rig.trust.send()
        #expect(rig.heard == [.began, .ended] && rig.isQuiet)
        rig.isTrusted = true; rig.trust.send()
        #expect(keys.installs == 2 && rig.isListening)
    }
    @Test func 系统不给装时等下一次授权变化再试() {
        keys.allows = false
        let token = rig.watch(); defer { token.cancel() }
        #expect(rig.isQuiet)
        keys.allows = true; rig.trust.send()
        #expect(rig.isListening)
    }
    @Test func 装上之前就按着的不算() {
        keys.held = [.command, .other]
        let token = rig.watch(); defer { token.cancel() }
        keys.hold(.command); keys.pass(5)
        #expect(rig.heard.isEmpty)
    }
    @Test func 服务放掉时监听跟着撤() {
        let keys = FakeKeyboard(), events = FakeSystemEvents()
        var center: CommandHoldCenter? = CommandHoldCenter(system: keys, events: events, isTrusted: { true }, trustChanges: { nil })
        weak let gone = center
        let token = center?.watch { _ in }
        keys.hold(.command)
        #expect(keys.monitors == 1)
        center = nil
        #expect(gone == nil && keys.monitors == 0 && events.observerCount == 0 && keys.timers.isEmpty)
        token?.cancel()
    }
    @Test func 系统的修饰键认得对() {
        #expect(HeldModifiers(.command) == .command && HeldModifiers([]) == [] && HeldModifiers([.command, .capsLock, .numericPad]) == .command)
        for flag in [NSEvent.ModifierFlags.shift, .option, .control, .function] {
            #expect(HeldModifiers(flag) == .other && HeldModifiers([.command, flag]) == [.command, .other])
        }
    }
}
