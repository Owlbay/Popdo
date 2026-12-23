import AppKit
@testable import CaptureShot
import Contracts
import Selection
import Testing
import ToolkitTestSupport

/// 扮演贴图（收图）、录屏（只收位置、先预览）与要授权的识字。截图组件的测试不碰别的真实组件。
final class Peer: ScriptedComponent {
    static var script = Script()
    nonisolated static let manifest = ComponentManifest(id: "test.peer", title: "对方", enabledByDefault: true, actions: [
        ActionDescriptor(id: "peer.take", title: "收图", accepts: [.image], entries: [.selectionToolbar], placement: .init(.primary, 70)),
        ActionDescriptor(id: "peer.ask", title: "外发", accepts: [.image], entries: [.selectionToolbar], effects: [.sendsNetwork], placement: .init(.more, 5)),
        ActionDescriptor(id: "peer.permit", title: "代填", accepts: [.image], entries: [.selectionToolbar], permissions: [.accessibility], placement: .init(.more, 6)),
        ActionDescriptor(id: "peer.live", title: "录屏", usesTarget: true, entries: [.selectionToolbar], controls: [.finish],
                         effects: [.startsLiveCapture], placement: .init(.more, 20)),
    ])
    let runner: ScriptRunner
    init(context: ComponentContext) throws(ActionError) { runner = ScriptRunner(context, Self.script) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { try await runner.perform(call) }
    func shutdown() async throws(ActionError) { try await runner.shutdown() }
}
/// 停在编码那一步的剪贴板；取消后不写，与正式实现一致。
@MainActor final class SlowClipboard: Clipboard {
    let gate = Gate()
    private(set) var writes = 0
    func write(_ content: Content) async throws(ActionError) {
        await gate.wait()
        if Task.isCancelled { throw .cancelled }
        writes += 1
    }
    func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content { throw .cancelled }
}
private let ownButtons = ["more", "save", "retake3", "retake5", "cancel", "copy"]
private func modes() -> [(ActionID, SelectionOptions)] {
    [("capture.shot.region", .init(mode: .region)), ("capture.shot.window", .init(mode: .window)), ("capture.shot.display", .init(mode: .display)),
     ("capture.shot.region.after3", .init(mode: .region, delay: .three)), ("capture.shot.region.after5", .init(mode: .region, delay: .five))]
}

@MainActor @Suite(.serialized) struct 截图 {
    let bench: Bench, selection: FakeSelection
    init() { Peer.script = Script(); bench = Bench(ShotComponent.self, Peer.self); selection = bench.addSelection() }

    func open(_ action: ActionID = "capture.shot.region") async throws -> Task<Result<Content, ActionError>, Never> {
        let task = try bench.router.start(Invocation(action: action, source: .menu))
        #expect(await eventually { selection.toolbar != nil })
        return task
    }
    /// 上一件事已经了结，可以再点。
    var isReady: Bool { bar?.isBusy == false }
    var bar: ShotToolbar? { selection.toolbar as? ShotToolbar }
    /// 越过「处理得久了才显示进度」的那半秒。
    func passHalfSecond() async throws { try await Task.sleep(for: .milliseconds(650)) }
    /// 工具栏下方显示的失败原因。
    var line: String? {
        guard case .failed(let words, _)? = bar?.status else { return nil }
        return words
    }

    // MARK: 只开截图组件（A05）

    @Test(arguments: modes()) func 只开截图组件_各入口都能复制与保存_取消不动剪贴板(_ action: ActionID, _ options: SelectionOptions) async throws {
        let bench = Bench(ShotComponent.self), selection = bench.addSelection()
        func open() async throws -> Task<Result<Content, ActionError>, Never> {
            let task = try bench.router.start(Invocation(action: action, source: .hotkey))
            #expect(await eventually { selection.toolbar != nil })
            selection.select()
            return task
        }
        var task = try await open()
        #expect(selection.options == options && selection.buttons == ownButtons)
        selection.pressEscape()
        #expect(await task.value == .failure(.cancelled) && bench.clipboard.writes.isEmpty && !selection.isOpen)
        task = try await open()
        selection.click("cancel")
        #expect(await task.value == .failure(.cancelled) && bench.clipboard.writes.isEmpty && !selection.isOpen)

        task = try await open()
        selection.pressReturn()
        _ = try await task.value.get()
        #expect(bench.clipboard.writes == [.image] && !selection.isOpen)
        #expect(try TestImage.pixel(#require(bench.clipboard.image), 0, 0) == [0, 255, 0, 255])

        task = try await open()
        selection.click("save")
        _ = try await task.value.get()
        #expect(bench.files.saved.count == 1 && bench.clipboard.writes.count == 1 && !selection.isOpen)   // 保存不碰剪贴板
        #expect(bench.failures.isEmpty)
        try await bench.runtime.disable(["capture.shot"])
        #expect(bench.ledger.entries(of: "capture.shot").isEmpty)
    }

    // MARK: 工具栏内容

    @Test func 选区的固定按键按页上的次序列出() {
        let keys = ShotComponent.manifest.actions.filter { $0.scope == .selection }
        #expect(keys.allSatisfy(\.isListed) && keys.map(\.title) == ["复制", "保存", "从中央开始", "换屏", "移动 1 像素", "移动 1 像素", "移动 1 像素", "移动 1 像素", "取消"])
        #expect(keys.map(\.suggestedKey) == [KeyCombo(36), KeyCombo(1, .command)] + [49, 48, 126, 125, 123, 124, 53].map { KeyCombo($0) })
        #expect(ShotComponent.manifest.symbol == "dot.viewfinder" && ShotComponent.manifest.actions.first { $0.id == "capture.shot.region" }?.symbol == "dot.viewfinder")
    }

    @Test func 工具栏随选定位置与组件开关增减() async throws {
        let task = try await open()
        #expect(selection.buttons == ["peer.take", "more", "save", "peer.ask", "peer.permit", "retake3", "retake5", "cancel", "copy"])   // 还没选定，不能录
        selection.select()
        #expect(selection.buttons == ["peer.take", "more", "save", "peer.ask", "peer.permit", "peer.live", "retake3", "retake5", "cancel", "copy"])
        try await bench.runtime.disable(["test.peer"])
        #expect(selection.buttons == ownButtons)
        try bench.runtime.enable(["test.peer"])
        #expect(selection.buttons.contains("peer.take") && selection.buttons.contains("peer.live"))
        selection.closeWindow()
        #expect(!selection.buttons.contains("peer.live"))
        selection.pressEscape()
        #expect(await task.value == .failure(.cancelled) && bench.clipboard.writes.isEmpty && bench.failures.isEmpty)
    }

    @Test func 复制久了写明在做什么_点那里的取消即收场() async throws {
        let slow = SlowClipboard()
        bench.capabilities.register(.clipboard) { _ in slow }
        let task = try await open()
        selection.select(); selection.pressReturn()
        #expect(await eventually { bar?.status == .working("正在复制") } && selection.buttons == ["cancel"])
        selection.click("cancel")
        slow.gate.open()
        #expect(await task.value == .failure(.cancelled) && slow.writes == 0 && !selection.isOpen)
    }

    // MARK: 失败与重试（A29）

    @Test func 复制失败选区仍在并说明原因_重试只写一次() async throws {
        let task = try await open()
        selection.select()
        bench.clipboard.error = .failed(.clipboard, "模拟失败")
        selection.pressReturn()
        #expect(await eventually { line == "没有复制：模拟失败" })
        #expect(selection.isOpen && selection.target != nil && bench.clipboard.writes.isEmpty && bench.ledger.entries().isEmpty)
        bench.clipboard.error = nil
        selection.pressReturn()
        _ = try await task.value.get()
        #expect(bench.clipboard.writes == [.image] && bench.failures.isEmpty)   // 原因在工具栏旁说过，不再另弹提示窗
    }

    @Test func 保存失败可重试_取消不算失败_期间选区让开() async throws {
        let task = try await open()
        selection.select()
        var asides: [Bool] = []
        bench.files.onSave = { asides.append(selection.isAside) }
        bench.files.error = .failed(.diskFull, "磁盘空间不足，图片没有保存")
        selection.click("save")
        #expect(await eventually { line == "没有保存：磁盘空间不足，图片没有保存" } && !selection.isAside && selection.isOpen)
        bench.files.error = .cancelled                                   // 用户在面板里点了取消
        selection.click("save")
        #expect(await eventually { asides.count == 2 && isReady } && !selection.isAside && selection.isOpen && selection.target != nil && line == nil)
        bench.files.error = nil
        selection.click("save")
        _ = try await task.value.get()
        #expect(asides == [true, true, true] && bench.files.saved.count == 1 && bench.clipboard.writes.isEmpty && !selection.isOpen)
    }

    @Test func 失败原因一直留着_不会被迟到的进度盖掉() async throws {
        let task = try await open()
        selection.select()
        bench.clipboard.error = .failed(.clipboard, "模拟失败")
        selection.pressReturn()
        #expect(await eventually { line == "没有复制：模拟失败" })
        try await passHalfSecond()
        #expect(line == "没有复制：模拟失败")
        bench.files.error = .cancelled
        selection.click("save")
        #expect(await eventually { line == nil && isReady })
        try await passHalfSecond()
        #expect(bar?.status == nil)
        selection.pressEscape()
        _ = await task.value
    }

    /// 选区让开时是在等用户，不是在处理；进度一出现旁白就会插播。
    @Test(arguments: ["save", "peer.permit", "peer.live"]) func 选区让开多久都不显示进度(_ button: String) async throws {
        let task = try await open(), gate = Gate()
        selection.select()
        bench.files.panel = gate; bench.files.error = .cancelled
        Peer.script.perform = { _, _ throws(ActionError) in await gate.wait(); throw .cancelled }
        var said: [String] = []
        bar?.announce = { said.append($0) }
        selection.click(button)
        #expect(await eventually { gate.arrivals == 1 } && selection.isAside)
        try await passHalfSecond()
        #expect(bar?.status == nil && said.isEmpty && selection.isAside)
        gate.open()
        #expect(await eventually { isReady } && !selection.isAside && bar?.status == nil)
        selection.pressEscape()
        _ = await task.value
    }

    /// 主按钮再做一次刚才那件事，不是一律复制。
    @Test func 点重试只重做刚才那一项_点收起只收浮条_工具栏一直在() async throws {
        let task = try await open()
        selection.select()
        let before = selection.buttons
        bench.files.error = .failed(.diskFull, "磁盘空间不足，图片没有保存")
        selection.click("save")
        #expect(await eventually { line != nil && isReady })
        #expect(selection.buttons == before + ["again", "dismiss"])
        selection.click("dismiss")
        #expect(bar?.status == nil && selection.buttons == before && selection.isOpen && selection.target != nil)
        selection.click("save")
        #expect(await eventually { line != nil && isReady })
        bench.files.error = nil
        selection.click("again")
        _ = try await task.value.get()
        #expect(bench.files.saved.count == 1 && bench.clipboard.writes.isEmpty && !selection.isOpen)
    }

    /// 同一扇窗口再试多半还是不行，主按钮换成「重新选」，另开一次选择。
    @Test func 窗口采集失败时主按钮是重新选_回车仍可重试() async throws {
        let task = try await open("capture.shot.window"), window = ScreenTarget.window(.init(number: 7, processID: 1))
        selection.select(window)
        selection.imageError = .failed(.capture, "没能截到这扇窗口")
        var said: [String] = []
        bar?.announce = { said.append($0) }
        for count in 1...2 {
            selection.pressReturn()
            #expect(await eventually { said.count == count && isReady } && selection.begun == 1)
            #expect(bar?.status == .failed("没截到这个窗口", again: .retake(.none)))
        }
        selection.click("again")
        #expect(await eventually { selection.begun == 2 && selection.toolbar != nil })
        #expect(selection.options == SelectionOptions(mode: .window) && selection.target == nil && bar?.status == nil)
        selection.imageError = nil
        selection.select(); selection.pressReturn()
        _ = try await task.value.get()
        #expect(bench.clipboard.writes == [.image] && bench.failures.isEmpty)
    }

    @Test func 对方拒收时选区仍在_原因写明是哪一项() async throws {
        let task = try await open()
        selection.select()
        for (error, words) in [(ActionError.needsSetup("还没有选择服务"), "还没有选择服务"), (.busy(nil, nil), "先结束正在进行的任务"),
                               (.needsPermission(.accessibility), "缺少权限，在「系统设置 › 隐私与安全性」里允许")] {
            Peer.script.perform = { _, _ throws(ActionError) in throw error }
            selection.click("peer.take")
            #expect(await eventually { line == "没有完成「收图」：\(words)" } && selection.isOpen && !selection.isAside)
        }
        #expect(bench.ledger.entries().isEmpty)
        // 换一扇窗口后，旧原因不再留着。
        selection.closeWindow()
        #expect(line == nil)
        selection.pressEscape()
        _ = await task.value
    }

    // MARK: 交付途中

    /// 编码大图要时间，这时按 Esc 也算取消：旧剪贴板不能被换掉。
    @Test(arguments: [true, false]) func 复制途中按Esc或点取消_不写剪贴板(_ usesKey: Bool) async throws {
        let slow = SlowClipboard()
        bench.capabilities.register(.clipboard) { _ in slow }
        let task = try await open()
        selection.select(); selection.pressReturn()
        #expect(await eventually { slow.gate.arrivals == 1 })
        if usesKey { selection.pressEscape() } else { selection.click("cancel") }
        try await Task.sleep(for: .milliseconds(5))
        slow.gate.open()
        #expect(await task.value == .failure(.cancelled) && slow.writes == 0 && !selection.isOpen && bench.ledger.entries().isEmpty)
    }

    @Test func 复制途中连按回车与别的按钮_只写一次_也不接着做别的() async throws {
        let slow = SlowClipboard()
        bench.capabilities.register(.clipboard) { _ in slow }
        let task = try await open()
        selection.select(); selection.pressReturn()
        #expect(await eventually { slow.gate.arrivals == 1 })
        selection.pressReturn(); selection.click("save"); selection.pressReturn()
        slow.gate.open()
        _ = try await task.value.get()
        #expect(slow.writes == 1 && bench.files.saved.isEmpty)
    }

    /// 多按的回车若留到失败之后，会在用户没再操作时又做一次；保存取消后更会变成复制。
    @Test func 途中多按的回车在失败后作废() async throws {
        let task = try await open(), gate = Gate()
        selection.select()
        bench.files.panel = gate; bench.files.error = .cancelled
        selection.click("save")
        #expect(await eventually { gate.arrivals == 1 })
        selection.pressReturn()
        gate.open()
        #expect(await eventually { !selection.isAside && isReady })
        try await Task.sleep(for: .milliseconds(20))
        #expect(selection.isOpen && bench.clipboard.writes.isEmpty)
        selection.pressEscape()
        #expect(await task.value == .failure(.cancelled))
    }

    @Test func 处理得久了才显示进度_结束即撤下() async throws {
        let task = try await open(), gate = Gate()
        selection.select()
        let bar = try #require(bar)
        Peer.script.perform = { _, _ throws(ActionError) in await gate.wait(); throw .cancelled }
        selection.click("peer.take")
        #expect(await eventually { gate.arrivals == 1 } && bar.status == nil)
        #expect(await eventually { bar.status == .working("正在处理") } && selection.buttons == ["cancel"])   // 替换工具栏，只留取消
        gate.open()
        #expect(await eventually { bar.status == nil } && selection.isOpen)
        selection.pressEscape()
        _ = await task.value
    }

    @Test func 保存面板开着时停用_面板收起且放得干净() async throws {
        let task = try await open(), gate = Gate()
        selection.select()
        bench.files.panel = gate
        selection.click("save")
        #expect(await eventually { gate.arrivals == 1 })
        try await bench.runtime.disable(["capture.shot"])                // 不抛释放失败
        #expect(await task.value == .failure(.cancelled) && !selection.isOpen && bench.ledger.entries().isEmpty)
        gate.open()
    }

    /// 屏幕自动熄灭也走这条路。图已经在手里，不能连同保存面板一起丢掉。
    @Test(arguments: [nil, ActionError.failed(.diskFull, "满了"), .cancelled]) func 保存面板开着时锁屏_仍能存完_没存成则如实报告(_ error: ActionError?) async throws {
        let task = try await open(), gate = Gate()
        selection.select()
        bench.files.panel = gate; bench.files.error = error
        selection.click("save")
        #expect(await eventually { gate.arrivals == 1 })
        selection.loseDisplay()
        try await Task.sleep(for: .milliseconds(5))
        gate.open()
        let result = await task.value
        if let error { #expect(result == .failure(error)) } else { _ = try result.get(); #expect(bench.files.saved.count == 1) }
        #expect(!selection.isOpen && bench.ledger.entries(of: "capture.shot").isEmpty && bench.failures == [error].compactMap(\.self).filter { $0 != .cancelled })
    }

    // MARK: 目标失效

    @Test func 窗口关闭回到选择_断屏则结束() async throws {
        let task = try await open()
        selection.select(); selection.closeWindow()
        selection.pressReturn(); try await Task.sleep(for: .milliseconds(20))
        #expect(selection.isOpen && bench.clipboard.writes.isEmpty)      // 没有目标，回车不起作用
        selection.select(); selection.pressReturn(); selection.closeWindow()   // 点定之后才关
        try await Task.sleep(for: .milliseconds(20))
        #expect(selection.isOpen && bench.clipboard.writes.isEmpty)
        selection.select(); selection.loseDisplay()
        #expect(await task.value == .failure(.stale) && !selection.isOpen)
    }

    /// 点了保存、还没开始存，窗口就关了：之后重新选好按回车仍是复制。
    @Test func 点过的按钮不会算到下一个目标上() async throws {
        let task = try await open()
        selection.select(); selection.click("save"); selection.closeWindow()
        #expect(await eventually { bench.files.saved.isEmpty && !selection.isAside })
        try await Task.sleep(for: .milliseconds(20))
        selection.select(); selection.pressReturn()
        _ = try await task.value.get()
        #expect(bench.clipboard.writes == [.image] && bench.files.saved.isEmpty)
    }

    // MARK: 交给别的组件（XFR-01、XFR-03、XFR-05、CAP-05）

    @Test func 交出图像_带上位置_不碰剪贴板_来源停用后仍可用() async throws {
        let task = try await open()
        var held: ImageRef?
        Peer.script.perform = { call, _ in
            #expect(call.target == FakeSelection.region && call.source == .selectionToolbar && !selection.isAside)
            if case .image(let image) = call.input { held = image }
            return .empty
        }
        selection.select(); selection.click("peer.take")
        _ = try await task.value.get()
        #expect(!selection.isOpen && bench.clipboard.writes.isEmpty)
        try await bench.runtime.disable(["capture.shot"])
        #expect(bench.ledger.entries().flatMap(\.holders).map(\.component) == ["test.peer"])
        #expect(try TestImage.pixel(#require(held).cgImage(), 0, 0) == [0, 255, 0, 255])
        held?.release(); held = nil
        #expect(bench.ledger.entries().isEmpty)
    }

    /// 对方要先确认或授权，它的窗口不能被选区层压住。
    @Test(arguments: ["peer.ask", "peer.permit"]) func 对方可能要询问时选区先让开_没成再回来(_ button: String) async throws {
        let task = try await open(), gate = Gate()
        selection.select()
        Peer.script.perform = { call, _ throws(ActionError) in
            #expect(call.input.kind == .image)
            await gate.wait(); throw .cancelled
        }
        selection.click(button)
        #expect(await eventually { gate.arrivals == 1 } && selection.isAside)
        gate.open()
        #expect(await eventually { !selection.isAside } && selection.isOpen && line == nil)
        selection.pressEscape()
        _ = await task.value
    }

    @Test func 转实时采集_预览里返回则选区回来_开始后才收场() async throws {
        let task = try await open(), preview = Gate(), live = Gate()
        selection.select()
        Peer.script.perform = { call, _ throws(ActionError) in
            #expect(call.input.kind == .empty && call.target == FakeSelection.region)   // 只有位置，没有像素
            await preview.wait(); throw .cancelled
        }
        selection.click("peer.live")
        #expect(await eventually { preview.arrivals == 1 } && selection.isAside && selection.isOpen)
        preview.open()
        #expect(await eventually { !selection.isAside && isReady } && selection.isOpen && selection.target != nil && line == nil)

        Peer.script.perform = { call, _ in call.report(SessionStatus("录制中")); await live.wait(); return .empty }
        selection.click("peer.live")
        _ = try await task.value.get()
        #expect(!selection.isOpen && bench.router.sessions.map(\.action.id) == ["peer.live"])
        try await bench.runtime.disable(["capture.shot"])                // 来源停用不影响录制
        #expect(bench.router.sessions.count == 1)
        live.open()
        #expect(await eventually { bench.router.sessions.isEmpty } && bench.failures.isEmpty)
    }

    // MARK: 延时与再次触发

    @Test(arguments: [(3, SelectionOptions.Delay.three), (5, .five)]) func 工具栏里延时重截_沿用原来的模式_只延这一次(_ seconds: Int, _ delay: SelectionOptions.Delay) async throws {
        var task = try await open("capture.shot.window")
        selection.select(); selection.click("retake\(seconds)")
        #expect(await eventually { selection.begun == 2 } && selection.options == SelectionOptions(mode: .window, delay: delay))
        #expect(await eventually { selection.toolbar != nil } && bench.clipboard.writes.isEmpty)
        selection.select(); selection.pressReturn()
        _ = try await task.value.get()
        #expect(bench.clipboard.writes == [.image])
        task = try await open("capture.shot.window")
        #expect(selection.options == SelectionOptions(mode: .window))
        selection.pressEscape()
        _ = await task.value
    }

    @Test func 延时重截的倒计时中取消_结束且不写剪贴板() async throws {
        let task = try await open()
        selection.select()
        selection.nextError = .cancelled
        selection.click("retake3")
        #expect(await task.value == .failure(.cancelled) && !selection.isOpen && bench.clipboard.writes.isEmpty && bench.failures.isEmpty)
    }

    @Test func 再次触发回到已有的选区_不另开一次_不弹提示() async throws {
        let task = try await open()
        selection.select()
        let shown = selection.reveals
        _ = try await bench.run("capture.shot.region", from: .hotkey)
        #expect(selection.reveals == shown + 1 && selection.begun == 1 && selection.target != nil && bar?.status == nil)
        // 换一种模式也一样，并说明原因。
        await #expect(throws: ActionError.cancelled) { try await bench.run("capture.shot.window", from: .hotkey) }
        #expect(selection.reveals == shown + 2 && selection.begun == 1 && bar?.status == .notice("先完成这次截图") && bench.failures.isEmpty)   // 不是失败样式
        #expect(selection.buttons.last == "dismiss" && !selection.buttons.contains("again"))
        selection.pressReturn()
        _ = try await task.value.get()
        #expect(bench.clipboard.writes == [.image])
    }

    /// 工具栏要到选定之后才出现，正忙时又要显示进度，这两种情形由选区层来写。
    @Test func 没选定或正忙时触发另一种模式_写在选区层上_不再另外提醒() async throws {
        let slow = SlowClipboard(), note = "先完成这次截图"
        bench.capabilities.register(.clipboard) { _ in slow }
        let task = try await open()
        var said: [String] = []
        try #require(bench.instance(ShotComponent.self)).remind = { said.append($0) }
        _ = try await bench.run("capture.shot.region", from: .hotkey)                            // 同一种模式就是回到选区
        #expect(selection.notices.isEmpty)
        await #expect(throws: ActionError.cancelled) { try await bench.run("capture.shot.window", from: .hotkey) }
        #expect(selection.notices == [note] && bar?.status == nil)
        selection.select()
        await #expect(throws: ActionError.cancelled) { try await bench.run("capture.shot.window", from: .hotkey) }
        #expect(selection.notices == [note] && bar?.status == .notice(note))                                     // 工具栏在，仍写在它旁边
        selection.pressReturn()
        #expect(await eventually { slow.gate.arrivals == 1 })
        await #expect(throws: ActionError.cancelled) { try await bench.run("capture.shot.display", from: .hotkey) }
        #expect(selection.notices == [note, note] && bar?.status == nil && said.isEmpty && bench.failures.isEmpty)
        slow.gate.open()
        _ = try await task.value.get()
        #expect(slow.writes == 1)
    }

    @Test func 选区让开时触发另一种模式_写不出来就用提示音与旁白() async throws {
        let task = try await open(), gate = Gate()
        var said: [String] = []
        try #require(bench.instance(ShotComponent.self)).remind = { said.append($0) }
        selection.select()
        bench.files.panel = gate
        selection.click("save")
        #expect(await eventually { gate.arrivals == 1 })
        await #expect(throws: ActionError.cancelled) { try await bench.run("capture.shot.window", from: .hotkey) }
        #expect(said.count == 1 && selection.notices.isEmpty && selection.isAside)
        gate.open()
        _ = try await task.value.get()
    }

    @Test func 保存面板开着时再次触发_选区不盖上来() async throws {
        let task = try await open(), gate = Gate()
        selection.select()
        bench.files.panel = gate
        selection.click("save")
        #expect(await eventually { gate.arrivals == 1 })
        _ = try await bench.run("capture.shot.region", from: .hotkey)
        #expect(selection.isAside && selection.begun == 1)
        gate.open()
        _ = try await task.value.get()
    }

    @Test func 没有授权时交给宿主说明_不开始选区() async throws {
        bench.permissions.granted = []
        await #expect(throws: ActionError.needsPermission(.screenCapture)) { try await bench.run("capture.shot.region") }
        #expect(bench.permissions.asked == [.screenCapture] && selection.begun == 0)
    }
}
