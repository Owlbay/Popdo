import Contracts
import CoreGraphics
import Hotkeys
import Testing
import ToolkitTestSupport
@testable import WindowsLayout

/// 两块屏（主屏横、右边竖）上走完整条路。屏幕、窗口、指针都是假的。
@MainActor @Suite struct 两块屏 {
    private let left = CGRect(x: 0, y: 30, width: 720, height: 870), top = CGRect(x: 1440, y: -170, width: 1080, height: 630)
    private func desk(_ settings: LayoutSettings? = nil, handoff: FakeHandoff? = nil) async throws -> Desk {
        let desk = try await Desk(settings: settings, handoff: handoff)
        desk.displays.displays.append(Desk.tall)
        return desk
    }
    private func sync(_ desk: Desk) async throws { _ = try await desk.component.perform(Invocation(action: LayoutComponent.sync, source: .settings)) }

    // MARK: 上一屏、下一屏

    @Test func 换屏_分区按竖屏重算_能还原() async throws {
        let desk = try await desk()
        try await desk.run(.firstThird)
        try await desk.run(.nextDisplay)
        #expect(desk.frame() == top && desk.frame(Desk.drawing) == Desk.home && desk.fakes.notices.shown.isEmpty)
        try await desk.run(.restore)
        #expect(desk.frame() == CGRect(x: 0, y: 30, width: 480, height: 870) && desk.component.engine.book[Desk.writing] == nil)
    }
    @Test func 两个方向都循环() async throws {
        let desk = try await desk()
        desk.displays.displays.append(screen(CGRect(x: -1440, y: 30, width: 1440, height: 870), uuid: "左屏"))
        try await desk.run(.maximize)
        var seen: [CGFloat] = []
        for _ in 0..<3 { try await desk.run(.nextDisplay); seen.append(desk.frame().minX) }
        #expect(seen == [1440, -1440, 0])
        seen = []
        for _ in 0..<3 { try await desk.run(.previousDisplay); seen.append(desk.frame().minX) }
        #expect(seen == [-1440, 1440, 0])
    }
    /// 大小没变的只挪一下，不去改大小；固定大小的窗口也能换屏。
    @Test func 自由摆放与大小固定的只写位置() async throws {
        for canResize in [true, false] {
            let desk = try await desk()
            desk.windows[Desk.writing].traits.canResize = canResize
            try await desk.run(.nextDisplay)
            #expect(desk.windows.writes.map(\.resize) == [false] && desk.frame().size == Desk.home.size && Desk.tall.visible.contains(desk.frame()))
        }
    }
    @Test func 换屏后连按从头来() async throws {
        var settings = LayoutSettings(); settings.cycleSizes = true
        let desk = try await desk(settings)
        try await desk.run(.leftHalf); try await desk.run(.nextDisplay); try await desk.run(.leftHalf)
        #expect(desk.frame() == CGRect(x: 1440, y: -170, width: 540, height: 1890))
        try await desk.run(.leftHalf)
        #expect(desk.frame().width == 720)
    }
    @Test func 一块屏时不可用_接上就有_拔掉就放开键() async throws {
        let desk = try await Desk(), registrar = FakeRegistrar(), next = LayoutAction.nextDisplay.id, tall = Desk.tall, main = desk.main
        let keys = desk.bench.startHotkeys(registrar, bindings: [next: HotkeyBinding(KeyCombo(0x7C, [.control, .option, .shift]))])
        try await sync(desk)
        #expect(await desk.failure(.nextDisplay) == .notAccepted && keys.state(of: next) == .suspended(.notAccepted) && desk.windows.writes.isEmpty)
        var changes = 0
        let watch = desk.bench.router.changes.observe { changes += 1 }
        desk.plug(main, tall)
        #expect(await eventually { keys.state(of: next) == .active } && desk.component.availability(of: next) == nil && changes == 1)
        desk.plug(main, tall)
        #expect(changes == 1, "屏幕数没变就不惊动宿主")
        try await desk.run(.nextDisplay, from: .hotkey)
        #expect(Desk.tall.visible.contains(desk.frame()))
        desk.plug(main)
        #expect(await eventually { keys.state(of: next) == .suspended(.notAccepted) } && registrar.handlers.isEmpty)
        watch.cancel()
    }

    // MARK: 受限（A33）

    /// 最小尺寸放不进竖屏：左上角仍在可用区里，提示并能还原。
    @Test func 换过去撑大了_标题栏够得着_能还原() async throws {
        let desk = try await desk()
        desk.windows[Desk.writing].least = CGSize(width: 1200, height: 700); desk.windows[Desk.writing].traits.frame = left
        try await desk.run(.nextDisplay)
        #expect(desk.frame() == CGRect(x: 1440, y: -170, width: 1200, height: 1890) && !Geometry.isOutOfReach(desk.frame(), in: Desk.tall.visible))
        #expect(desk.fakes.notices.visible.map(\.title) == ["已达到窗口尺寸限制"] && desk.fakes.notices.visible.first?.button == "还原")
        #expect(desk.component.engine.book[Desk.writing] == .init(home: desk.main, before: left, after: desk.frame(), place: Desk.tall))
    }
    /// 撑大后两头都伸出竖屏：补一次位置，补在竖屏上。
    @Test func 换过去够不着标题栏_补一次位置() async throws {
        let desk = try await desk()
        desk.windows[Desk.writing].traits.frame = left
        desk.windows[Desk.writing].least = CGSize(width: 1100, height: 2000); desk.windows[Desk.writing].growsUpLeft = true
        try await desk.run(.nextDisplay)
        #expect(desk.windows.writes.map(\.resize) == [true, false] && desk.frame().origin == Desk.tall.visible.origin)
    }
    /// 应用撑大了自己、大半探进隔壁屏：它还在该在的屏上，标题栏也够得着，就不再动它。
    private func grown(_ action: LayoutAction, from frame: CGRect, least: CGFloat, upLeft: Bool = false, _ screens: Display...) async throws -> Desk {
        let desk = try await Desk()
        desk.plug(screens)
        desk.windows[Desk.writing].traits.frame = frame
        desk.windows[Desk.writing].least = CGSize(width: least, height: 0); desk.windows[Desk.writing].growsUpLeft = upLeft
        try await desk.run(action)
        #expect(desk.windows.writes.count == 1 && desk.fakes.notices.visible.map(\.title) == ["已达到窗口尺寸限制"])
        return desk
    }
    @Test func 撑大后探进隔壁屏_不送过去() async throws {
        let main = screen(CGRect(x: 0, y: 30, width: 1440, height: 870)), lower = screen(CGRect(x: 1440, y: 90, width: 1440, height: 870), uuid: "右屏")
        let stretched = CGRect(x: 960, y: 30, width: 1100, height: 870)
        #expect(try await grown(.lastThird, from: Desk.home, least: 1100, main, lower).frame() == stretched)
        // 左上角本来就在那里，只是改大小。
        #expect(try await grown(.lastThird, from: CGRect(x: 960, y: 30, width: 900, height: 500), least: 1100, main, lower).frame() == stretched)
        // 往左撑，探进左边那块。
        let higher = screen(CGRect(x: 1440, y: -30, width: 1440, height: 870), uuid: "右屏")
        #expect(try await grown(.firstThird, from: CGRect(x: 1600, y: 100, width: 1100, height: 600), least: 1100, upLeft: true, main, higher).frame() == CGRect(x: 820, y: -30, width: 1100, height: 870))
    }
    @Test func 换屏后撑大探回原来的屏_不送回去() async throws {
        let main = screen(CGRect(x: 0, y: 30, width: 1440, height: 870)), tall = screen(CGRect(x: -1080, y: -170, width: 1080, height: 1890), uuid: "竖屏")
        let desk = try await grown(.previousDisplay, from: CGRect(x: 720, y: 30, width: 720, height: 435), least: 1400, main, tall)
        #expect(desk.frame() == CGRect(x: -540, y: -170, width: 1400, height: 945))
    }
    /// 没肯换屏、只在原地撑大，大半探进要去的那块：照原来那块屏看，标题栏够得着就不动。
    @Test func 没肯换屏又撑大_也不拉过去() async throws {
        let desk = try await Desk(), lower = screen(CGRect(x: 1440, y: 90, width: 1440, height: 800), uuid: "右屏")
        desk.plug(desk.main, lower)
        desk.windows[Desk.writing].traits.frame = CGRect(x: 960, y: 30, width: 480, height: 870)
        desk.windows[Desk.writing].least = CGSize(width: 1100, height: 0); desk.windows[Desk.writing].ignoresPosition = true
        try await desk.run(.nextDisplay)
        #expect(desk.frame() == CGRect(x: 960, y: 30, width: 1100, height: 800) && desk.windows.writes.count == 1)
    }
    /// 应用只收下了大小、没肯换屏：不算到位，也不把它从原来的屏上拉来拉去。
    @Test func 没肯换屏_留在原处还能还原() async throws {
        let desk = try await desk()
        desk.windows[Desk.writing].traits.frame = CGRect(x: 0, y: 30, width: 480, height: 870); desk.windows[Desk.writing].ignoresPosition = true
        try await desk.run(.nextDisplay)
        #expect(desk.frame() == CGRect(x: 0, y: 30, width: 1080, height: 630) && desk.windows.writes.count == 1)
        #expect(desk.fakes.notices.visible.first?.button == "还原")
        desk.windows[Desk.writing].ignoresPosition = false
        try await desk.run(.restore)
        #expect(desk.frame() == CGRect(x: 0, y: 30, width: 480, height: 870) && desk.component.engine.book[Desk.writing] == nil)
    }
    @Test func 完全不让动_记录不变() async throws {
        let desk = try await desk()
        try await desk.run(.leftHalf)
        let record = desk.component.engine.book[Desk.writing]
        desk.windows[Desk.writing].canPlace = false
        #expect(await desk.failure(.nextDisplay) == told("「写作」的窗口不能移动"))
        #expect(desk.frame() == left && desk.component.engine.book[Desk.writing] == record && record != nil)
    }
    /// 跨屏还原只成了一半，标题栏又落到屏幕外：补一次位置，记录留着。
    @Test func 还原一半时标题栏也够得着() async throws {
        let desk = try await desk()
        try await desk.run(.nextDisplay)
        desk.windows[Desk.writing].least = CGSize(width: 1500, height: 1000); desk.windows[Desk.writing].growsUpLeft = true
        try await desk.run(.restore)
        #expect(!Geometry.isOutOfReach(desk.frame(), in: desk.main.visible) && desk.frame().origin == CGPoint(x: 0, y: 30))
        #expect(desk.component.engine.book[Desk.writing]?.before == Desk.home && desk.fakes.notices.visible.first?.button == "重试")
        desk.windows[Desk.writing].least = .zero; desk.windows[Desk.writing].growsUpLeft = false
        try await desk.run(.restore)
        #expect(desk.frame() == Desk.home && desk.component.engine.book[Desk.writing] == nil)
    }

    // MARK: 断屏（WIN-13）

    /// 窗口原来铺满竖屏，换到主屏之后竖屏被拔掉。
    private func unplugged(handoff: FakeHandoff? = nil) async throws -> Desk {
        let desk = try await desk(handoff: handoff)
        desk.windows[Desk.writing].traits.frame = Desk.tall.visible
        try await desk.run(.previousDisplay)
        #expect(desk.frame() == desk.main.visible && desk.component.engine.book[Desk.writing]?.home == Desk.tall)
        desk.plug(desk.main)
        return desk
    }
    private static let landing = CGRect(x: 180, y: 30, width: 1080, height: 870)

    @Test func 原来的屏断开_先问_取消就什么也不动() async throws {
        let desk = try await unplugged(), before = desk.frame(), record = desk.component.engine.book[Desk.writing], writes = desk.windows.writes.count
        #expect(await desk.failure(.restore) == .cancelled)
        let question = try #require(desk.fakes.prompts.asked.first)
        #expect(question.title == "原来的屏幕已断开" && question.detail == nil && question.buttons.map(\.title) == ["取消", "还原到这块屏幕"] && question.buttons.map(\.role) == [.cancel, .primary])
        #expect(desk.frame() == before && desk.windows.writes.count == writes && desk.component.engine.book[Desk.writing] == record && desk.fakes.notices.shown.isEmpty && desk.bench.failures.isEmpty)
    }
    @Test func 答应了_放到现在这块屏的可见范围里() async throws {
        let desk = try await unplugged()
        // 系统收回窗口时又挪过，不算用户挪的，照样能还原。
        desk.windows[Desk.writing].traits.frame = CGRect(x: 600, y: 200, width: 800, height: 700)
        desk.fakes.prompts.answer = { _ in Answer(button: "restore") }
        try await desk.run(.restore)
        #expect(desk.frame() == Self.landing && desk.component.engine.book[Desk.writing] == nil && desk.fakes.notices.shown.isEmpty)
        #expect(await desk.failure(.restore) == told("没有可还原的布局"))
    }
    /// 三种情形之一：断屏后只还原了一部分。以后按这块屏重试，不再问。
    @Test func 断屏还原了一部分_重试不再问() async throws {
        let desk = try await unplugged()
        desk.fakes.prompts.answer = { _ in Answer(button: "restore") }
        desk.windows[Desk.writing].traits.frame = CGRect(x: 600, y: 200, width: 700, height: 500); desk.windows[Desk.writing].ignoresSize = true
        try await desk.run(.restore)
        #expect(desk.fakes.notices.visible.map(\.title) == ["只还原了位置"] && desk.component.engine.book[Desk.writing] == .init(home: desk.main, before: Self.landing, after: desk.frame(), place: desk.main))
        desk.windows[Desk.writing].ignoresSize = false
        try await desk.run(.restore)
        #expect(desk.frame() == Self.landing && desk.fakes.prompts.asked.count == 1 && desk.component.engine.book[Desk.writing] == nil)
    }
    /// 三种情形之二：完全没动。原来那条留着，屏幕接回来还能回去。
    @Test func 断屏还原失败_记录留着_屏幕接回来能回原处() async throws {
        let desk = try await unplugged(), record = desk.component.engine.book[Desk.writing]
        desk.fakes.prompts.answer = { _ in Answer(button: "restore") }
        desk.windows[Desk.writing].ignoresSize = true; desk.windows[Desk.writing].ignoresPosition = true
        #expect(await desk.failure(.restore) == told("「写作」的窗口不能移动"))
        #expect(desk.component.engine.book[Desk.writing] == record && record != nil)
        desk.windows[Desk.writing].ignoresSize = false; desk.windows[Desk.writing].ignoresPosition = false
        desk.plug(desk.main, Desk.tall)
        try await desk.run(.restore)
        #expect(desk.frame() == Desk.tall.visible && desk.fakes.prompts.asked.count == 1)
    }
    /// 接回来时换了位置和分辨率：按新的可用区换算，不送到屏幕外。
    @Test func 接回来换了位置_按新的样子换算() async throws {
        let desk = try await unplugged(), now = screen(CGRect(x: 1440, y: 530, width: 900, height: 1500), uuid: "竖屏")
        desk.plug(desk.main, now)
        try await desk.run(.restore)
        #expect(now.visible.contains(desk.frame()) && desk.frame().size == now.visible.size && desk.fakes.prompts.asked.isEmpty)
    }
    @Test func 问着的时候窗口又排过_答应的不算数() async throws {
        let desk = try await unplugged(), window = Gate()
        desk.fakes.prompts.window = window; desk.fakes.prompts.answer = { _ in Answer(button: "restore") }
        async let restoring = desk.failure(.restore)
        #expect(await eventually { desk.fakes.prompts.asked.count == 1 })
        async let again = desk.failure(.restore)
        await settled()
        #expect(desk.fakes.prompts.asked.count == 1, "已经问着了，不再叠一个")
        try await desk.run(.leftHalf)
        window.open()
        let results = await [restoring, again]
        #expect(results == [.cancelled, .cancelled])
        #expect(desk.frame() == left && desk.fakes.prompts.asked.count == 1)
    }
    @Test func 问着的时候关掉插件_窗口不动() async throws {
        let desk = try await unplugged(), before = desk.frame()
        desk.fakes.prompts.window = Gate(); desk.fakes.prompts.answer = { _ in Answer(button: "restore") }
        async let restoring = desk.failure(.restore)
        #expect(await eventually { desk.fakes.prompts.asked.count == 1 })
        try await desk.bench.runtime.disable(["windows.layout"])
        #expect(await restoring != nil)
        #expect(desk.frame() == before && desk.bench.ledger.entries().isEmpty)
    }
    @Test func 没有询问能力时只提示() async throws {
        let desk = try await Desk(without: [Capability.prompts.id])
        try await desk.run(.leftHalf)
        desk.plug(screen(CGRect(x: 0, y: 30, width: 1440, height: 870), uuid: "另一块"))
        #expect(await desk.failure(.restore) == told("原来的屏幕已断开"))
        #expect(desk.frame() == left && desk.component.engine.book[Desk.writing] != nil)
    }

    // MARK: 屏还在，坐标变了

    /// 外接屏是主屏，窗口在左边的笔记本上；拔掉外接屏后笔记本成了主屏，窗口跟着它平移，用户什么也没做。
    private static let laptop = screen(CGRect(x: -1440, y: 30, width: 1440, height: 870), uuid: "笔记本")
    private static let alone = screen(CGRect(x: 0, y: 30, width: 1440, height: 870), uuid: "笔记本")
    private static let nook = CGRect(x: -1300, y: 100, width: 800, height: 600)
    private func onLaptop() async throws -> Desk {
        let desk = try await Desk()
        desk.plug(screen(CGRect(x: 0, y: 30, width: 1920, height: 1050)), Self.laptop)
        desk.windows[Desk.writing].traits.frame = Self.nook
        return desk
    }
    private func unplugMain(_ desk: Desk) { desk.windows[Desk.writing].traits.frame.origin.x += 1440; desk.plug(Self.alone) }

    @Test func 主屏换了坐标平移_照样能还原() async throws {
        let desk = try await onLaptop()
        try await desk.run(.leftHalf)
        unplugMain(desk)
        #expect(desk.frame() == left)
        try await desk.run(.restore)
        #expect(desk.frame() == Self.nook.offsetBy(dx: 1440, dy: 0) && desk.component.engine.book[Desk.writing] == nil && desk.fakes.prompts.asked.isEmpty)
    }
    @Test func 坐标平移后又自己挪过_不算数() async throws {
        let desk = try await onLaptop()
        try await desk.run(.leftHalf)
        unplugMain(desk)
        desk.windows[Desk.writing].traits.frame.origin.x += 40
        #expect(await desk.failure(.restore) == told("没有可还原的布局"))
        #expect(desk.frame() == left.offsetBy(dx: 40, dy: 0) && desk.component.engine.book[Desk.writing] == nil)
    }
    /// 还原了一半之后才平移：重试仍认得。
    @Test func 还原一半后坐标平移_还能重试() async throws {
        let desk = try await onLaptop()
        try await desk.run(.leftHalf)
        desk.windows[Desk.writing].ignoresSize = true
        try await desk.run(.restore)
        desk.windows[Desk.writing].ignoresSize = false
        unplugMain(desk)
        try await desk.run(.restore)
        #expect(desk.frame() == Self.nook.offsetBy(dx: 1440, dy: 0) && desk.component.engine.book[Desk.writing] == nil)
    }
    /// 从外接屏还原回笔记本，只成了一半：窗口已经在笔记本上，之后跟着笔记本平移。
    @Test func 跨屏还原一半后坐标平移_还能重试() async throws {
        let desk = try await onLaptop()
        desk.windows[Desk.writing].traits.frame = CGRect(x: -1440, y: 30, width: 720, height: 870)
        try await desk.run(.nextDisplay)
        desk.windows[Desk.writing].ignoresSize = true
        try await desk.run(.restore)
        #expect(desk.frame() == CGRect(x: -1440, y: 30, width: 960, height: 1050))
        desk.windows[Desk.writing].ignoresSize = false
        unplugMain(desk)
        try await desk.run(.restore)
        #expect(desk.frame() == left && desk.component.engine.book[Desk.writing] == nil)
    }
    /// 还原没等到回应、后来照做了，再平移：已经在原位，没有可还原的。
    @Test func 还原稍后才照做又平移_不再还原() async throws {
        let desk = try await onLaptop()
        try await desk.run(.leftHalf)
        desk.windows[Desk.writing].silence = .late
        _ = await desk.failure(.restore)
        desk.windows[Desk.writing].arrive()
        unplugMain(desk)
        #expect(await desk.failure(.restore) == told("没有可还原的布局"))
        #expect(desk.frame() == Self.nook.offsetBy(dx: 1440, dy: 0) && desk.component.engine.book[Desk.writing] == nil)
    }
    /// 没等到回应的那次：后来照做了能还原；一直没照做、还停在原位的，没有可还原的。
    @Test func 没等到回应又平移_照样分得清() async throws {
        for hasArrived in [true, false] {
            let desk = try await onLaptop()
            desk.windows[Desk.writing].silence = .late
            _ = await desk.failure(.leftHalf)
            if hasArrived { desk.windows[Desk.writing].arrive() } else { desk.windows[Desk.writing].silence = nil }
            unplugMain(desk)
            let failure = await desk.failure(.restore), home = Self.nook.offsetBy(dx: 1440, dy: 0)
            #expect(failure == (hasArrived ? nil : told("没有可还原的布局")) && desk.frame() == home)
        }
    }

    // MARK: 接缝（WIN-11）

    private static let grip = CGPoint(x: 300, y: 110)
    private func snapping(seam: Bool, _ mode: SnapMode = .direct) async throws -> (Desk, FakeHandoff) {
        var settings = LayoutSettings(); settings.set(mode); settings.seamSnap = seam
        let handoff = FakeHandoff(), desk = try await desk(settings, handoff: handoff)
        handoff.answer = { [weak desk, weak handoff] () async throws(ActionError) in
            guard let desk, let call = handoff?.calls.last, case .window(let window) = call.target else { return }
            _ = try await desk.component.perform(Invocation(action: call.action, source: call.entry, target: .window(window)))
        }
        try await sync(desk)
        desk.pointer.send(.pressed, at: Self.grip); desk.pointer.send(.dragged, at: Self.grip)
        move(desk, to: CGPoint(x: 700, y: 450))
        return (desk, handoff)
    }
    private func move(_ desk: Desk, to point: CGPoint) {
        desk.windows[Desk.writing].traits.frame = Desk.home.offsetBy(dx: point.x - Self.grip.x, dy: point.y - Self.grip.y)
        desk.pointer.send(.dragged, at: point)
    }
    private func settled() async { for _ in 0..<20 { await Task.yield() } }
    private let rightHalf = CGRect(x: 720, y: 30, width: 720, height: 870), tallLeft = CGRect(x: 1440, y: -170, width: 540, height: 1890)

    @Test func 默认拖过接缝不吸附_外沿照常() async throws {
        let (desk, handoff) = try await snapping(seam: false)
        move(desk, to: CGPoint(x: 1436, y: 450)); move(desk, to: CGPoint(x: 1443, y: 450))
        await settled()
        #expect(desk.preview.shown.isEmpty && desk.wait.asked.isEmpty)
        // 竖屏左边高出主屏的那一段没有邻居，指针挡得住：马上出落点。
        move(desk, to: CGPoint(x: 1443, y: -100))
        #expect(desk.preview.visible == tallLeft)
        move(desk, to: CGPoint(x: 1443, y: 450))
        desk.pointer.send(.released, at: CGPoint(x: 1443, y: 450))
        await settled()
        #expect(handoff.calls.isEmpty && desk.windows.writes.isEmpty)
    }
    @Test func 打开后停满三百毫秒才有落点_松手放在这一侧() async throws {
        let (desk, handoff) = try await snapping(seam: true)
        move(desk, to: CGPoint(x: 1436, y: 450)); move(desk, to: CGPoint(x: 1438, y: 460))
        #expect(await eventually { desk.wait.asked == [.milliseconds(300)] } && desk.preview.shown.isEmpty, "同一侧里移动不重新计时")
        desk.wait.pass()   // 指针停着，没有新事件
        #expect(await eventually { desk.preview.visible == rightHalf })
        move(desk, to: CGPoint(x: 1435, y: 470)); #expect(desk.preview.visible == rightHalf && desk.wait.asked.count == 1)
        desk.pointer.send(.released, at: CGPoint(x: 1435, y: 470))
        #expect(await eventually { desk.frame() == rightHalf } && handoff.calls.map(\.action) == ["windows.rightHalf"])
    }
    @Test func 越到另一块屏重新计时_只认新的那块() async throws {
        let (desk, _) = try await snapping(seam: true)
        move(desk, to: CGPoint(x: 1436, y: 450))
        #expect(await eventually { desk.wait.asked.count == 1 })
        move(desk, to: CGPoint(x: 1443, y: 450))
        #expect(await eventually { desk.wait.asked.count == 2 })
        desk.wait.pass(0); await settled()
        #expect(desk.preview.shown.isEmpty, "旧的到点不算")
        desk.wait.pass(1)
        #expect(await eventually { desk.preview.visible == tallLeft })
        // 出了落点再越回去：先收，再从头等。
        move(desk, to: CGPoint(x: 1436, y: 450))
        #expect(desk.preview.visible == nil)
        #expect(await eventually { desk.wait.asked.count == 3 })
        desk.wait.pass(2)
        #expect(await eventually { desk.preview.visible == rightHalf })
    }
    @Test func 没停够就松手_离开_取消都不吸附() async throws {
        let ways: [(Desk) -> Void] = [{ _ in }, { $0.pointer.send(.dragged, at: CGPoint(x: 1300, y: 450)) }, { $0.pointer.send(.escape) }, { $0.bench.events.send(.displaysChanged) }]
        for (index, leave) in ways.enumerated() {
            let (desk, handoff) = try await snapping(seam: true)
            move(desk, to: CGPoint(x: 1436, y: 450))
            #expect(await eventually { desk.wait.asked.count == 1 })
            leave(desk)
            desk.pointer.send(.released, at: desk.pointer.point)
            #expect(desk.component.pendingDrop == nil)
            desk.wait.pass(); await settled()
            #expect(desk.preview.shown.isEmpty && handoff.calls.isEmpty && desk.windows.writes.isEmpty, "\(index)")
        }
    }
    @Test func 按住按键的方式_松开就重新计时() async throws {
        let (desk, _) = try await snapping(seam: true, .modifier)
        move(desk, to: CGPoint(x: 1436, y: 450)); await settled()
        #expect(desk.wait.asked.isEmpty)
        desk.pointer.modifiers = [.option]; desk.pointer.send(.modifiers)
        #expect(await eventually { desk.wait.asked.count == 1 })
        desk.pointer.modifiers = []; desk.pointer.send(.modifiers)
        desk.wait.pass(); await settled()
        #expect(desk.preview.shown.isEmpty)
        desk.pointer.modifiers = [.option]; desk.pointer.send(.modifiers)
        #expect(await eventually { desk.wait.asked.count == 2 })
        desk.wait.pass()
        #expect(await eventually { desk.preview.visible == rightHalf })
    }
    /// 吸附落在竖屏，还原回到主屏上拖动之前的位置。
    @Test func 拖到竖屏底边_放成上中下_还原回主屏() async throws {
        let (desk, handoff) = try await snapping(seam: false), bottom = CGPoint(x: 1600, y: 1719)
        move(desk, to: bottom)
        #expect(desk.preview.visible == top, "底边左段是「左三分之一」，竖屏上是上三分之一")
        desk.pointer.send(.released, at: bottom)
        #expect(await eventually { desk.frame() == top } && handoff.calls.count == 1)
        try await desk.run(.restore)
        #expect(desk.frame() == Desk.home)
    }
    @Test func 松手后那块屏断开了_不送到屏幕外() async throws {
        let desk = try await desk(), main = desk.main
        desk.component.pendingDrop = PendingDrop(window: Desk.writing, display: Desk.tall, before: Desk.home)
        desk.plug(main)
        try await desk.call(.leftHalf, from: .windowSnap)
        #expect(desk.frame() == Desk.home && desk.windows.writes.isEmpty && desk.component.pendingDrop == nil)
    }
}
