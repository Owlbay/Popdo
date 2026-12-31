import Contracts
import CoreGraphics
import Foundation
import Testing
import ToolkitTestSupport
@testable import WindowsLayout

@MainActor @Suite struct 执行布局 {
    private let left = CGRect(x: 0, y: 30, width: 720, height: 870)

    @Test func 放到分区_写一次_不提示_记下原位置() async throws {
        let desk = try await Desk()
        try await desk.run(.leftHalf)
        #expect(desk.frame() == left && desk.frame(Desk.drawing) == Desk.home)
        #expect(desk.windows.writes.count == 1 && desk.windows.writes[0].resize && desk.fakes.notices.shown.isEmpty && desk.bench.failures.isEmpty)
        #expect(desk.component.engine.book[Desk.writing] == .init(home: desk.displays.displays[0], before: Desk.home, after: left, place: desk.displays.displays[0]))
    }
    @Test func 已经在那里时不写也不改还原点() async throws {
        let desk = try await Desk()
        try await desk.run(.leftHalf)
        let record = desk.component.engine.book[Desk.writing]
        try await desk.run(.leftHalf)
        #expect(desk.windows.writes.count == 1 && desk.component.engine.book[Desk.writing] == record && desk.fakes.notices.shown.isEmpty)
    }
    /// 连续调整只还原上一步；还原成功后没有第二次可还原，不来回切换。
    @Test func 还原只退一步_成功后就没有了() async throws {
        let desk = try await Desk()
        try await desk.run(.leftHalf); try await desk.run(.maximize)
        #expect(desk.frame() == CGRect(x: 0, y: 30, width: 1440, height: 870))
        try await desk.run(.restore)
        #expect(desk.frame() == left && desk.component.engine.book[Desk.writing] == nil)
        #expect(await desk.failure(.restore) == told("没有可还原的布局"))
        #expect(desk.frame() == left && desk.fakes.notices.visible.map(\.title) == ["没有可还原的布局"])
    }
    @Test func 每扇窗各记各的() async throws {
        let desk = try await Desk()
        try await desk.run(.leftHalf); try await desk.run(.rightHalf, on: Desk.drawing)
        try await desk.run(.restore)
        #expect(desk.frame() == Desk.home && desk.frame(Desk.drawing) == CGRect(x: 720, y: 30, width: 720, height: 870))
        try await desk.run(.restore, on: Desk.drawing)
        #expect(desk.frame(Desk.drawing) == Desk.home)
    }
    /// 用户自己挪过之后，还原不能把他摆好的位置冲掉。
    @Test func 手动挪过就作废() async throws {
        let desk = try await Desk()
        try await desk.run(.leftHalf)
        desk.windows[Desk.writing].traits.frame = CGRect(x: 300, y: 200, width: 700, height: 500)
        #expect(await desk.failure(.restore) == told("没有可还原的布局"))
        #expect(desk.frame() == CGRect(x: 300, y: 200, width: 700, height: 500) && desk.component.engine.book[Desk.writing] == nil)
    }
    @Test func 应用有最小尺寸_不提示_能还原_只写一次() async throws {
        let desk = try await Desk()
        desk.windows[Desk.writing].least = CGSize(width: 780, height: 400)
        try await desk.run(.firstThird)
        #expect(desk.frame() == CGRect(x: 0, y: 30, width: 780, height: 870) && desk.windows.writes.count == 1)
        #expect(desk.fakes.notices.visible.isEmpty && desk.bench.failures.isEmpty)
        try await desk.run(.restore)
        #expect(desk.frame() == Desk.home && desk.fakes.notices.visible.isEmpty)
    }
    /// 撑大后上沿和左边都到了屏幕外：只补一次位置，不改大小，标题栏回到够得着的地方。
    @Test func 撑大后标题栏够不着_补一次位置() async throws {
        let desk = try await Desk()
        desk.windows[Desk.writing].least = CGSize(width: 1500, height: 1000); desk.windows[Desk.writing].growsUpLeft = true
        try await desk.run(.rightHalf)
        #expect(desk.windows.writes.map(\.resize) == [true, false])
        #expect(desk.frame() == CGRect(x: 0, y: 30, width: 1500, height: 1000) && desk.fakes.notices.visible.isEmpty)
        #expect(desk.component.engine.book[Desk.writing] == .init(home: desk.displays.displays[0], before: Desk.home, after: desk.frame(), place: desk.displays.displays[0]))
    }
    @Test func 补了位置也没用_不再写第三次() async throws {
        let desk = try await Desk()
        desk.windows[Desk.writing].traits.frame.origin.y = -50; desk.windows[Desk.writing].ignoresPosition = true
        try await desk.run(.rightHalf)
        #expect(desk.windows.writes.map(\.resize) == [true, false] && desk.frame() == CGRect(x: 100, y: -50, width: 720, height: 870))
        #expect(desk.fakes.notices.visible.isEmpty)
    }
    /// 只接受移动的应用：留下原矩形，不提示，可以还原。
    @Test func 应用只接受移动() async throws {
        let desk = try await Desk()
        desk.windows[Desk.writing].ignoresSize = true
        try await desk.run(.bottomRight)
        #expect(desk.frame() == CGRect(x: 720, y: 465, width: 800, height: 600))
        #expect(desk.component.engine.book[Desk.writing]?.before == Desk.home && desk.fakes.notices.visible.isEmpty)
        try await desk.run(.restore)
        #expect(desk.frame() == Desk.home)
    }
    @Test func 完全失败不动还原点() async throws {
        let desk = try await Desk()
        try await desk.run(.leftHalf)
        let record = desk.component.engine.book[Desk.writing]
        desk.windows[Desk.writing].canPlace = false
        #expect(await desk.failure(.maximize) == told("「写作」的窗口不能移动"))
        desk.windows[Desk.writing].canPlace = true; desk.windows[Desk.writing].ignoresSize = true; desk.windows[Desk.writing].ignoresPosition = true
        #expect(await desk.failure(.bottomRight) == told("「写作」的窗口不能移动"))
        #expect(desk.frame() == left && desk.component.engine.book[Desk.writing] == record && desk.fakes.notices.visible.first?.button == "排除")
    }
    @Test func 还原了一部分_留着可以重试() async throws {
        let desk = try await Desk()
        try await desk.run(.leftHalf)
        desk.windows[Desk.writing].ignoresSize = true
        try await desk.run(.restore)
        #expect(desk.frame() == CGRect(x: 100, y: 100, width: 720, height: 870))
        let notice = try #require(desk.fakes.notices.visible.first)
        #expect(notice.title == "只还原了位置" && notice.button == "重试" && desk.component.engine.book[Desk.writing]?.before == Desk.home)
        desk.windows[Desk.writing].ignoresSize = false
        try await desk.run(.restore)
        #expect(desk.frame() == Desk.home && desk.component.engine.book[Desk.writing] == nil && desk.fakes.notices.visible.isEmpty)
    }
    @Test func 大小固定的窗口可贴左右边缘和居中_只改位置() async throws {
        let desk = try await Desk()
        desk.windows[Desk.writing].traits.canResize = false
        #expect(await desk.failure(.maximize) == told("「写作」窗口大小固定"))
        #expect(desk.windows.writes.isEmpty && desk.fakes.notices.visible.first?.button == nil)
        try await desk.run(.leftHalf)
        #expect(desk.frame() == CGRect(x: 0, y: 100, width: 800, height: 600))
        try await desk.run(.rightHalf)
        #expect(desk.frame() == CGRect(x: 640, y: 100, width: 800, height: 600))
        try await desk.run(.restore)
        #expect(desk.frame().minX == 0 && desk.frame().size == Desk.home.size)
        try await desk.run(.center)
        #expect(desk.frame() == CGRect(x: 320, y: 165, width: 800, height: 600) && !desk.windows.writes.contains(where: \.resize))
    }
    @Test func 没有合适的窗口就说清楚_一次也不写() async throws {
        let desk = try await Desk()
        #expect(await desk.failure(.leftHalf, on: nil) == told("没有可移动的窗口"))
        #expect(desk.fakes.notices.shown.last?.near == nil && desk.fakes.notices.shown.last?.tone == .plain)
        for change in [{ $0.isMinimized = true }, { $0.isFullScreen = true }, { $0.isModal = true }, { $0.subrole = "AXFloatingWindow" }] as [(inout WindowTraits) -> Void] {
            let desk = try await Desk()
            change(&desk.windows[Desk.writing].traits)
            #expect(await desk.failure(.leftHalf) == told("没有可移动的窗口"))
            #expect(desk.windows.writes.isEmpty)
        }
        let own = ScreenTarget.Window(number: 1, processID: 999)
        #expect(await desk.failure(.leftHalf, on: own) == told("没有可移动的窗口"))
        #expect(desk.windows.writes.isEmpty)
    }
    @Test func 对方不回应或认不出这扇窗_当作不能移动() async throws {
        for fault in [WindowFault.unresponsive, .notFound] {
            let desk = try await Desk()
            desk.windows[Desk.writing].fault = fault
            #expect(await desk.failure(.leftHalf) == told("「写作」的窗口不能移动"))
            #expect(desk.windows.writes.isEmpty)
        }
    }

    // MARK: 写过之后没有回应

    /// 窗口已经动了，只是对方没回应：从窗口列表看结果，还原点照记。
    @Test func 布局写完读不回来_已经照做的算做成() async throws {
        let desk = try await Desk()
        desk.windows[Desk.writing].silence = .applied
        try await desk.run(.leftHalf)
        #expect(desk.frame() == left && desk.fakes.notices.shown.isEmpty && desk.windows.writes.count == 1)
        #expect(desk.component.engine.book[Desk.writing] == .init(home: desk.displays.displays[0], before: Desk.home, after: left, place: desk.displays.displays[0]))
        // 只照做了一部分：不提示，仍能还原。
        desk.windows[Desk.writing].ignoresSize = true
        try await desk.run(.bottomRight)
        #expect(desk.frame() == CGRect(x: 720, y: 465, width: 720, height: 870) && desk.fakes.notices.shown.isEmpty)
        desk.windows[Desk.writing].silence = nil; desk.windows[Desk.writing].ignoresSize = false
        try await desk.run(.restore)
        #expect(desk.frame() == left && desk.component.engine.book[Desk.writing] == nil)
    }
    /// 稍后才照做，或窗口列表里也查不到：操作前的位置都留着，对方恢复后能还原。
    @Test func 布局写完看不出结果_恢复后仍能还原() async throws {
        for silence in [FakeWindow.Silence.late, .unlisted] {
            let desk = try await Desk()
            desk.windows[Desk.writing].silence = silence
            #expect(await desk.failure(.leftHalf) == told("「写作」的窗口不能移动"))
            desk.windows.state.withLock { $0.unlisted = [] }
            desk.windows[Desk.writing].arrive()
            #expect(desk.frame() == left)
            try await desk.run(.restore)
            #expect(desk.frame() == Desk.home && desk.component.engine.book[Desk.writing] == nil, "\(silence)")
        }
    }
    /// 到底没照做的那次不顶掉上一条还原点；没有上一条时也不会凭空还原。
    @Test func 布局写完始终没照做_上一条还原点还能用() async throws {
        let desk = try await Desk()
        desk.windows[Desk.writing].silence = .late
        #expect(await desk.failure(.leftHalf) == told("「写作」的窗口不能移动"))
        desk.windows[Desk.writing].silence = nil
        #expect(await desk.failure(.restore) == told("没有可还原的布局"))
        #expect(desk.frame() == Desk.home && desk.windows.writes.count == 1)
        try await desk.run(.leftHalf)
        desk.windows[Desk.writing].silence = .late
        _ = await desk.failure(.maximize); _ = await desk.failure(.topHalf)
        desk.windows[Desk.writing].silence = nil
        try await desk.run(.restore)
        #expect(desk.frame() == Desk.home)
    }
    @Test func 还原写完读不回来_留着可以重试() async throws {
        for silence in [FakeWindow.Silence.applied, .late, .unlisted] {
            let desk = try await Desk()
            try await desk.run(.leftHalf)
            desk.windows[Desk.writing].silence = silence; desk.windows[Desk.writing].ignoresSize = true
            try await desk.run(.restore)
            #expect(desk.fakes.notices.visible.map(\.title) == [silence == .applied ? "只还原了位置" : "没有完全还原"] && desk.fakes.notices.visible.first?.button == "重试", "\(silence)")
            desk.windows.state.withLock { $0.unlisted = [] }
            desk.windows[Desk.writing].arrive()
            #expect(desk.frame() == CGRect(x: 100, y: 100, width: 720, height: 870))
            desk.windows[Desk.writing].ignoresSize = false
            try await desk.run(.restore)
            #expect(desk.frame() == Desk.home && desk.component.engine.book[Desk.writing] == nil && desk.fakes.notices.visible.isEmpty, "\(silence)")
        }
    }
    /// 还原没等到回应：一直没动时可以再来；稍后自己到位了就没有要还原的。
    @Test func 还原写完没有照做_重试或已经到位() async throws {
        for arrives in [false, true] {
            let desk = try await Desk()
            try await desk.run(.leftHalf)
            desk.windows[Desk.writing].silence = .late
            try await desk.run(.restore)
            #expect(desk.frame() == left && desk.fakes.notices.visible.first?.button == "重试")
            desk.windows[Desk.writing].silence = nil
            if arrives {
                desk.windows[Desk.writing].arrive()
                #expect(await desk.failure(.restore) == told("没有可还原的布局"))
            } else { try await desk.run(.restore) }
            #expect(desk.frame() == Desk.home && desk.component.engine.book[Desk.writing] == nil && desk.windows.writes.count == (arrives ? 2 : 3))
        }
    }
    @Test func 没等到回应的那次不算进连按() async throws {
        var settings = LayoutSettings(); settings.cycleSizes = true
        let desk = try await Desk(settings: settings)
        try await desk.run(.leftHalf)
        desk.windows[Desk.writing].silence = .late
        _ = await desk.failure(.leftHalf)
        #expect(desk.component.engine.cycle == nil)
    }

    /// 编号会复用：排队期间窗口关了，不去动别的窗口。
    @Test func 窗口已经关了就不执行() async throws {
        let desk = try await Desk()
        desk.windows.close(Desk.writing)
        #expect(await desk.failure(.leftHalf) == .stale)
        #expect(desk.windows.writes.isEmpty && desk.frame(Desk.drawing) == Desk.home)
        try await desk.run(.leftHalf, on: Desk.drawing)
        desk.windows.close(Desk.drawing); desk.windows[Desk.writing] = FakeWindow(traits: WindowTraits(role: "AXWindow", frame: Desk.home))
        try await desk.run(.leftHalf)
        #expect(desk.component.engine.book.windows == [Desk.writing])   // 关掉的那扇顺带清了
    }
    @Test func 记录只留最近六十四扇() {
        var book = RestoreBook()
        for number in 0..<70 { book.apply(.set(.init(home: screen(.zero), before: .zero, after: .zero, place: screen(.zero))), to: .init(number: UInt32(number), processID: 1)) }
        #expect(book.windows.count == 64 && book[.init(number: 5, processID: 1)] == nil && book[.init(number: 69, processID: 1)] != nil)
    }

    // MARK: 循环与间距

    @Test func 连按切换大小_默认关_换窗换动作或挪过就从头来() async throws {
        let desk = try await Desk()
        try await desk.run(.leftHalf); try await desk.run(.leftHalf)
        #expect(desk.frame() == left)
        LayoutSettings.update(in: desk.fakes.vault.preferences("windows.layout", version: 1)) { $0.cycleSizes = true }
        var widths: [CGFloat] = []
        for _ in 0..<4 { try await desk.run(.leftHalf); widths.append(desk.frame().width) }
        #expect(widths == [720, 960, 480, 720])
        try await desk.run(.leftHalf, on: Desk.drawing); try await desk.run(.leftHalf)
        #expect(desk.frame().width == 720 && desk.frame(Desk.drawing).width == 720)
        try await desk.run(.leftHalf); #expect(desk.frame().width == 960)
        desk.windows[Desk.writing].traits.frame.origin.x = 60
        try await desk.run(.leftHalf); #expect(desk.frame() == left)
        try await desk.run(.rightHalf); try await desk.run(.rightHalf)
        #expect(desk.frame() == CGRect(x: 480, y: 30, width: 960, height: 870))
    }
    @Test func 间距随设置立即生效() async throws {
        var settings = LayoutSettings(); settings.screenMargin = 8; settings.windowGap = 8
        let desk = try await Desk(settings: settings)
        try await desk.run(.rightHalf)
        #expect(desk.frame() == CGRect(x: 724, y: 38, width: 708, height: 854))
        LayoutSettings.update(in: desk.fakes.vault.preferences("windows.layout", version: 1)) { $0.screenMargin = 0; $0.windowGap = 0 }
        try await desk.run(.leftHalf)
        #expect(desk.frame() == left)
    }

    @Test func 平滑过渡首尾准确_全程不越过目标() {
        let from = CGRect(x: -1512, y: 24, width: 1512, height: 840)
        let to = CGRect(x: 500, y: 32, width: 500, height: 832)
        let frames = (0...280).map { WindowMotion.frame(from: from, to: to, time: Double($0) / 280) }
        #expect(frames.first == from && frames.last == to)
        #expect(abs(WindowMotion.progress(40.0 / 280) - 0.073) < 0.001)
        #expect(zip(frames, frames.dropFirst()).allSatisfy { a, b in
            a.minX <= b.minX && a.minY <= b.minY && a.maxX <= b.maxX && b.maxY == to.maxY
        })
    }

    @Test func 平滑移动中途转向_从实际位置接手_还原不会停在中间帧() async throws {
        let desk = try await Desk()
        desk.component.engine.environment.allowsMotion = { true }
        desk.windows.state.withLock { $0.hold = true }
        async let first = desk.failure(.leftHalf)
        #expect(await eventually { desk.windows.state.withLock { $0.held } == 1 })
        let halfway = CGRect(x: 33, y: 53, width: 746, height: 780)
        desk.windows[Desk.writing].traits.frame = halfway
        async let second = desk.failure(.rightHalf)
        #expect(await eventually { desk.windows.state.withLock { $0.isStopped } })
        desk.windows.state.withLock { $0.hold = false }
        let results = await [first, second]
        #expect(results == [.cancelled, nil])
        #expect(desk.windows.state.withLock { $0.animatedFrom } == halfway)
        #expect(desk.frame().minX == 720 && desk.windows.writes.count == 1)
        try await desk.run(.restore)
        #expect(desk.frame() == Desk.home && desk.fakes.notices.shown.isEmpty)
    }

    /// 动画走到一半时再按一个动作，放行后等两个都结束。
    private func interrupt(_ first: LayoutAction, with second: LayoutAction, on desk: Desk) async -> [ActionError?] {
        desk.component.engine.environment.allowsMotion = { true }
        desk.windows.state.withLock { $0.hold = true; $0.held = 0 }
        async let one = desk.failure(first)
        #expect(await eventually { desk.windows.state.withLock { $0.held } == 1 })
        async let two = desk.failure(second)
        for _ in 0..<20 { await Task.yield() }
        desk.windows.state.withLock { $0.hold = false }
        return await [one, two]
    }
    @Test func 从当前大小推算的动作_等在途动画落位再算() async throws {
        let desk = try await Desk()
        #expect(await interrupt(.leftHalf, with: .larger, on: desk) == [nil, nil])
        let still = try await Desk()
        try await still.run(.leftHalf); try await still.run(.larger)
        #expect(desk.frame() == still.frame())
    }
    @Test func 换屏途中再按左半屏_放到新屏上() async throws {
        let desk = try await Desk()
        desk.plug(desk.main, Desk.tall)
        #expect(await interrupt(.nextDisplay, with: .leftHalf, on: desk) == [nil, nil])
        #expect(desk.frame() == CGRect(x: 1440, y: -170, width: 540, height: 1890))
    }
    @Test func 大小固定的窗口贴边途中按最大化_照样贴到边() async throws {
        let desk = try await Desk()
        desk.windows[Desk.writing].traits.canResize = false
        #expect(await interrupt(.rightHalf, with: .maximize, on: desk) == [nil, told("「写作」窗口大小固定")])
        #expect(desk.frame().minX == 640)
    }
    /// 转向的那一步又被别的窗口顶掉，这扇就停在半路；之后再排它，仍能还原到第一步前。
    @Test func 停在半路后先排了别的窗口_还原点仍是第一步前() async throws {
        let desk = try await Desk()
        desk.component.engine.environment.allowsMotion = { true }
        desk.windows.state.withLock { $0.hold = true }
        async let first = desk.failure(.leftHalf)
        #expect(await eventually { desk.windows.state.withLock { $0.held } == 1 })
        desk.windows[Desk.writing].traits.frame = CGRect(x: 33, y: 53, width: 746, height: 780)
        async let second = desk.failure(.rightHalf)
        #expect(await eventually { desk.windows.state.withLock { $0.isStopped } })
        async let other = desk.failure(.leftHalf, on: Desk.drawing)
        for _ in 0..<20 { await Task.yield() }
        desk.windows.state.withLock { $0.hold = false }
        #expect(await [first, second, other] == [.cancelled, .cancelled, nil])
        try await desk.run(.rightHalf); try await desk.run(.restore)
        #expect(desk.frame() == Desk.home)
    }

    @Test func 系统减少动态效果或用户关掉动画时直接落位() async throws {
        let desk = try await Desk()
        try await desk.run(.leftHalf)
        #expect(desk.windows.state.withLock { $0.animatedFrom } == nil)
        desk.component.engine.environment.allowsMotion = { true }
        LayoutSettings.update(in: desk.fakes.vault.preferences("windows.layout", version: 1)) { $0.smoothMovement = false }
        try await desk.run(.rightHalf)
        #expect(desk.windows.state.withLock { $0.animatedFrom } == nil && desk.frame().minX == 720)
    }

    // MARK: 排队与停用

    /// 正在写的做完，等着的只留最后一个，中间的不真做。
    @Test func 快速连按时顶掉中间那步() async throws {
        let desk = try await Desk()
        desk.windows.state.withLock { $0.hold = true }
        async let first = desk.failure(.leftHalf)
        #expect(await eventually { desk.windows.state.withLock { $0.held } == 1 })
        async let second = desk.failure(.topHalf)
        for _ in 0..<20 { await Task.yield() }
        async let third = desk.failure(.rightHalf)
        for _ in 0..<20 { await Task.yield() }
        desk.windows.state.withLock { $0.hold = false }
        let results = await [first, second, third]
        #expect(results == [nil, .cancelled, nil])
        #expect(desk.windows.writes.map(\.rect.minX) == [0, 720] && desk.frame() == CGRect(x: 720, y: 30, width: 720, height: 870))
        #expect(desk.fakes.notices.shown.isEmpty)
    }
    /// 关掉时等在途的写完，之后不再改窗口；窗口停在关掉那一刻的位置。
    @Test func 关闭插件不动现有窗口_记录与订阅清空() async throws {
        var settings = LayoutSettings(); settings.exclude(.init(bundleID: "test.other", name: "别的"))
        let desk = try await Desk(settings: settings)
        try await desk.run(.leftHalf)
        #expect(desk.apps.watcherCount == 1)
        let component = desk.component, count = desk.windows.writes.count
        try await desk.bench.runtime.disable(["windows.layout"])
        #expect(desk.frame() == left && desk.windows.writes.count == count && component.engine.book.windows.isEmpty && component.engine.cycle == nil)
        #expect(desk.apps.watcherCount == 0 && desk.bench.ledger.entries().isEmpty && !desk.isLive)
        #expect(await desk.failure(.restore) == .disabled("windows.layout"))
        // 再打开时没有上一次的记录。
        try desk.bench.runtime.enable(["windows.layout"]); try await desk.start()
        #expect(await desk.failure(.restore) == told("没有可还原的布局"))
        #expect(desk.frame() == left)
    }
    /// 停用只等收尾一小会儿。整组并行时排队等主线程就能把它用完，所以放在自己的进程里跑。
    @Test func 写到一半关闭_不再接着写() async throws {
        await #expect(processExitsWith: .success) { do { try await 执行布局().stopsHalfway() } catch { Issue.record("\(error)") } }
    }
    private func stopsHalfway() async throws {
        let desk = try await Desk()
        desk.windows.state.withLock { $0.hold = true }
        async let running = desk.failure(.leftHalf)
        #expect(await eventually { desk.windows.state.withLock { $0.held } == 1 })
        async let off: Void = desk.bench.runtime.disable(["windows.layout"])
        #expect(await eventually { desk.windows.state.withLock { $0.isStopped } })   // 停用已经叫停了这一次，再放行
        desk.windows.state.withLock { $0.hold = false }
        let result = await running
        try await off
        #expect(result == .disabled("windows.layout") || result == .cancelled)
        #expect(desk.windows.writes.isEmpty && desk.frame() == Desk.home && desk.bench.ledger.entries().isEmpty)
    }
}
