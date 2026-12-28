import Contracts
import Foundation
@testable import MouseScroll
import ScrollEvents
import Testing
import ToolkitTestSupport

/// 规格第 9 节「没有正常退出」：开始前加一，正常断开后清零，到 2 先不开始。
@MainActor @Suite struct 没有正常退出 {
    @Test func 开始前就记上_正常断开后清零() async throws {
        let desk = try Desk()
        #expect(desk.crashes == 0)
        try await desk.sync()
        #expect(desk.crashes == 1 && desk.scroll.begins == 1)
        #expect(await eventually { desk.state == .running } && desk.crashes == 1)
        try await desk.bench.runtime.disable([Desk.id])
        #expect(desk.crashes == 0 && desk.component == nil)
    }
    @Test func 一次_直接恢复_关掉后清零() async throws {
        let desk = try Desk(.with { $0.flips = true; $0.crashes = 1 })
        try await desk.start()
        #expect(desk.crashes == 2 && desk.isTicked && desk.component?.trouble == nil)
        // 正开着，这时的 2 不是上次留下的。
        try await desk.sync(); desk.fakes.permissions.changes.send()
        #expect(desk.isTicked && desk.scroll.begins == 1 && desk.component?.trouble == nil)
        try await desk.bench.runtime.disable([Desk.id])
        #expect(desk.crashes == 0)
    }
    @Test func 两次_不开始_授权变了也不开_点继续才开() async throws {
        let desk = try Desk(.with { $0.flips = true; $0.crashes = 2 })
        try await desk.sync()
        desk.fakes.permissions.changes.send(); try await desk.sync()
        await desk.settle()
        #expect(desk.scroll.begins == 0 && desk.crashes == 2 && desk.component?.trouble == .crashed)
        try await desk.perform(MouseScrollComponent.carryOn)
        #expect(await eventually { desk.state == .running } && desk.scroll.begins == 1 && desk.crashes == 1 && desk.isTicked)
        // 又点到一次（按钮还没来得及收起）：不动正开着的，也不把次数清掉。
        try await desk.perform(MouseScrollComponent.carryOn)
        #expect(desk.scroll.begins == 1 && desk.crashes == 1)
    }
    @Test func 两次之后从菜单点开也算继续() async throws {
        let desk = try Desk(.with { $0.flips = true; $0.crashes = 5 })
        try await desk.sync()
        #expect(!desk.isTicked)
        try await desk.toggle()
        #expect(await eventually { desk.state == .running } && desk.crashes == 1 && desk.scroll.begins == 1)
    }
    @Test func 暂停再继续_重新开始_多少次都不会越加越多() async throws {
        let desk = try Desk(.both)
        try await desk.start()
        for _ in 1...3 {
            try await desk.toggle()
            #expect(await eventually { desk.crashes == 0 })
            try await desk.toggle()
            #expect(await eventually { desk.state == .running } && desk.crashes == 1)
            desk.scroll.session?.report(.passthrough(.slow))
            try await desk.perform(MouseScrollComponent.restart)
            #expect(await eventually { desk.state == .running } && desk.crashes == 1)
            // 看护自己重开：服务只报状态，不另开一次。
            desk.scroll.session?.report(.starting); desk.scroll.session?.report(.running)
            #expect(desk.crashes == 1)
        }
        #expect(desk.scroll.begins == 7)
    }
    /// 没在拦截时退出，不是滚轮的事。
    @Test(arguments: [ScrollState.needsPermission, .refused(.blocked), .refused(.partial)]) func 系统不让用时次数是零_反复试也不加(_ state: ScrollState) async throws {
        let desk = try Desk()
        desk.scroll.opening = [.starting, state]
        try await desk.sync()
        for _ in 1...3 {
            #expect(await eventually { desk.state == state && desk.crashes == 0 })
            desk.fakes.permissions.changes.send()
            await desk.settle()
        }
        #expect(desk.scroll.begins == 4 && desk.crashes == 0 && desk.component?.trouble != .crashed)
    }
    @Test func 服务没让开始时次数不变() async throws {
        let desk = try Desk(.with { $0.flips = true; $0.crashes = 1 }), other = try desk.scroll.begin(ScrollRules(.flipping).policy, for: desk.bench.ledger.host) { _ in }
        try await desk.sync()
        #expect(desk.component?.trouble == .failed && desk.crashes == 1)
        other.cancel()
    }
    /// 关掉时没等到收尾：滚轮早已还回去，线程晚些才退出。那时组件已经关闭，凭据也作废了，仍要清零。
    @Test func 关掉以后才收完尾的也清零() async throws {
        let desk = try Desk()
        try await desk.start()
        desk.scroll.finishes = false
        await #expect(throws: ActionError.self) { try await desk.bench.runtime.disable([Desk.id]) }
        #expect(desk.crashes == 1)
        desk.scroll.finishes = true
        try await desk.bench.runtime.release(Desk.id)
        #expect(desk.crashes == 0 && desk.component == nil)
    }
    @Test func 退出应用时清零() async throws {
        let desk = try Desk()
        try await desk.start()
        try await desk.bench.runtime.prepareToQuit()
        #expect(desk.crashes == 0 && desk.saved == .flipping && desk.scroll.session?.isGone == true)
    }
    @Test func 停下以后偏好被重置_不替它存回一份() async throws {
        let desk = try Desk()
        try await desk.start()
        desk.scroll.finishes = false
        desk.scroll.session?.cancel()
        desk.fakes.vault.reset(Desk.id)
        desk.scroll.finishes = true
        try await desk.bench.runtime.disable([Desk.id])
        #expect(!desk.fakes.vault.hasSaved(Desk.id))
    }
}
