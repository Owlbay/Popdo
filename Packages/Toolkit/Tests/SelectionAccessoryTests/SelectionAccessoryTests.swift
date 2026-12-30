import AppKit
@testable import CaptureShot
import Contracts
import Look
@testable import Selection
import StillCapture
import Testing
import ToolkitTestSupport

/// 两套共用 `Reader` 的脚本，不能同时跑。
@MainActor @Suite(.serialized) enum 附属卡 {}

extension 附属卡 { @MainActor @Suite struct 选区层 {
    private let table = Table()
    private var holder: Holder { table.holder }
    private var session: ActiveSelection { table.session! }
    /// 选区层看得见吗：让开或收场之后写不出字。
    private var isShown: Bool { session.notify("在吗") }

    @Test func 尚未框选_面板收不到键时Esc也能取消() async throws {
        let keys = FakeRegistrar(), escape = KeyCombo(53)
        table.reserveEscape = table.bench.startHotkeys(keys).reserveSelectionEscape
        let task = try table.bench.router.start(Invocation(action: "capture.shot.region", source: .hotkey))
        try #require(await eventually { table.container != nil })
        let back = session.stepAside()
        #expect(keys.handlers[escape] == nil)
        back()
        try #require(keys.handlers[escape] != nil)
        keys.release(escape)
        #expect(table.overlay != nil)
        keys.press(escape)
        #expect(await table.finish(task) == .failure(.cancelled) && table.isClean)
        #expect(keys.handlers[escape] == nil && table.bench.clipboard.writes.isEmpty)
    }

    @Test func 截图采集未完成就按Esc_不等画面_也不留快捷键() async throws {
        let keys = FakeRegistrar(), escape = KeyCombo(53), gate = Gate()
        table.reserveEscape = table.bench.startHotkeys(keys).reserveSelectionEscape
        table.capture.set { $0.gate = gate }
        defer { gate.open() }
        let task = try table.bench.router.start(Invocation(action: "capture.shot.region", source: .hotkey))
        try #require(await eventually { gate.arrivals == 1 })
        try #require(keys.handlers[escape] != nil)
        keys.press(escape)
        #expect(await table.finish(task) == .failure(.cancelled))
        #expect(keys.handlers[escape] == nil && table.session == nil && table.bench.clipboard.writes.isEmpty)
    }

    @Test func 框选完成交还Esc_其他应用占用时不抢键() async throws {
        let keys = FakeRegistrar(), escape = KeyCombo(53)
        table.reserveEscape = table.bench.startHotkeys(keys).reserveSelectionEscape
        let first = try await table.open()
        #expect(keys.handlers[escape] == nil)
        table.escape()
        #expect(await table.finish(first) == .failure(.cancelled))
        var count = 0
        try keys.register(escape) { if $0 { count += 1 } }
        let second = try table.bench.router.start(Invocation(action: "capture.shot.region", source: .hotkey))
        try #require(await eventually { table.container != nil })
        table.escape()
        #expect(await table.finish(second) == .failure(.cancelled))
        keys.press(escape)
        #expect(count == 1)
    }

    // MARK: 内容版本

    @Test func 改选后版本过期_收场后关闭_每次选区一个来源() async throws {
        let task = try await table.open(), first = session.version
        #expect(first.isCurrent)
        table.overlay?.send(.moved(CGPoint(x: 900, y: 900)))                    // 只是路过
        table.overlay?.send(.down(CGPoint(x: 1500, y: 900))); table.overlay?.send(.up)   // 误点
        #expect(first.isCurrent)
        table.press(124)                                                        // 键盘微调
        let second = session.version
        #expect(!first.isCurrent && !first.isClosed && second.isCurrent && second.sharesSource(with: first))
        table.select(CGRect(x: 700, y: 400, width: 100, height: 80))            // 重画
        #expect(!second.isCurrent)
        var seen: [Bool] = []
        let last = session.version, watch = session.changes.observe { [session] in seen.append(last.isCurrent || session.version.isCurrent) }
        defer { watch.cancel() }
        table.escape()
        #expect(last.isClosed && seen == [false])
        await table.finish(task)
        let again = try await table.open()
        #expect(session.version.isCurrent && !session.version.sharesSource(with: last))
        table.escape()
        await table.finish(again)
    }

    @Test func 换到另一块屏也算改选() async throws {
        let table = Table(screens: 2), task = try await table.open("capture.shot.display"), session = table.session!
        let version = session.version
        table.press(124)
        #expect(!version.isCurrent && session.version.isCurrent)
        table.escape()
        await table.finish(task)
    }

    // MARK: 交接

    @Test func 带着版本交接_不收场_挂上卡按钮点亮_撤掉后熄灭() async throws {
        let task = try await table.open(), before = table.buttons.map { $0.identifier!.rawValue }
        try await table.show()
        let call = try #require(holder.call)
        #expect(call.version == session.version && call.source == .selectionToolbar && call.input.kind == .image && call.target == session.target)
        #expect(table.lit == ["reader.text"] && session.accessory == "reader.text" && table.bar?.status == nil)
        #expect(table.buttons.map { $0.identifier!.rawValue } == before)          // 一个不少
        #expect(table.button("copy")?.title == "复制图片" && table.button("copy")?.toolTip == "复制图片")   // 回车归卡，这里不再写回车
        #expect(table.bench.clipboard.writes.isEmpty && table.bench.ledger.entries().map(\.label).allSatisfy { $0.hasPrefix("冻结画面") })   // 图已各自放手
        holder.slot?.detach()
        #expect(table.lit.isEmpty && session.accessory == nil && table.button("copy")?.title == "复制 ⏎" && holder.ends == 0)
        table.enter()
        _ = try await table.finish(task).get()
        #expect(table.bench.clipboard.writes == [.image] && table.isClean)
    }

    @Test func 没有这个字段的动作照旧_不带版本_交完即收场() async throws {
        var got: Invocation?
        Reader.script.perform = { call, _ in call.input.release(); got = call; return .empty }
        let task = try await table.open()
        table.click("reader.keep")
        _ = try await table.finish(task).get()
        #expect(got != nil && got?.version == nil && table.isClean)
    }

    /// OCR 的 `perform` 可能一直等到用户复制完才返回。
    @Test func 对方的调用还没返回_卡挂上后工具栏就可用() async throws {
        let gate = Gate()
        Reader.script.perform = { [holder] call, _ throws(ActionError) in try holder.attach(for: call); await gate.wait(); return .empty }
        let task = try await table.open()
        try await table.show()
        #expect(table.lit == ["reader.text"] && table.bench.router.sessions.count == 2)
        table.click("copy")
        _ = try await table.finish(task).get()
        #expect(table.bench.clipboard.writes == [.image] && holder.ends == 1)
        gate.open()
        #expect(await eventually { table.bench.router.sessions.isEmpty } && table.isClean && table.bench.failures.isEmpty)
    }

    @Test func 没挂卡就失败_说明原因且可重试_挂卡之前可以取消() async throws {
        let task = try await table.open()
        Reader.script.perform = { call, _ throws(ActionError) in call.input.release(); throw .needsSetup("还没有选择服务") }
        table.click("reader.text")
        #expect(await eventually { table.bar?.status == .failed("没有完成「OCR」：还没有选择服务", again: .stay("reader.text", asks: false)) })
        Reader.script.perform = { [holder] call, _ throws(ActionError) in try holder.attach(for: call); return .empty }
        table.click("again")
        #expect(await eventually { session.accessory == "reader.text" && table.isReady } && table.bar?.status == nil)
        holder.slot?.detach()

        let gate = Gate()
        var refused: ActionError?
        Reader.script.perform = { [holder] call, _ throws(ActionError) in
            await gate.wait()
            do throws(ActionError) { try holder.attach(for: call) } catch { refused = error; throw error }
            return .empty
        }
        table.click("reader.text")
        #expect(await eventually { gate.arrivals == 1 })
        table.escape()
        #expect(await table.finish(task) == .failure(.cancelled))
        gate.open()                                                              // 对方识完才来，已经没有地方挂
        #expect(await eventually { refused == .stale && table.bench.router.sessions.isEmpty } && table.isClean && table.bench.failures.isEmpty)
    }

    @Test func 要先授权的动作_挂卡之前让开_挂上后回来() async throws {
        let gate = Gate()
        Reader.script.perform = { [holder] call, _ throws(ActionError) in await gate.wait(); try holder.attach(for: call); return .empty }
        let task = try await table.open()
        table.click("reader.permit")
        #expect(await eventually { gate.arrivals == 1 } && !isShown)
        gate.open()
        #expect(await eventually { table.isReady && session.accessory == "reader.permit" } && isShown)
        table.escape(); table.escape()
        await table.finish(task)
    }

    // MARK: 按键

    @Test func 回车归卡的主按钮_Esc先撤卡_再按才关选区() async throws {
        let task = try await table.open()
        try await table.show()
        table.enter(); table.enter()
        try await Task.sleep(for: .milliseconds(10))
        #expect(holder.pressed == 2 && table.bench.clipboard.writes.isEmpty && session.accessory != nil)
        table.escape()
        #expect(holder.ends == 1 && session.accessory == nil && session.target != nil && isShown && session.version.isCurrent)
        table.enter()
        _ = try await table.finish(task).get()
        #expect(holder.pressed == 2 && table.bench.clipboard.writes == [.image])

        let again = try await table.open()
        try await table.show()
        table.escape(); table.escape()
        #expect(await table.finish(again) == .failure(.cancelled) && table.isClean && table.bench.clipboard.writes.count == 1)
    }

    @Test func 还没有主按钮时回车不起作用_换上之后才归它() async throws {
        let task = try await table.open()
        Reader.script.perform = { [holder] call, _ throws(ActionError) in
            call.input.release()
            holder.slot = try Reader.accessories!.attach(card(), for: call, primary: nil)
            return .empty
        }
        try await table.show()
        table.enter()
        try await Task.sleep(for: .milliseconds(10))
        #expect(table.bench.clipboard.writes.isEmpty && session.accessory != nil)
        var pressed = 0
        let result = card(470, 200)
        holder.slot?.replace(result) { pressed += 1 }
        table.layOut(); table.enter()
        #expect(pressed == 1 && table.container?.card === result && result.window != nil && result.frame.height == 200)
        table.escape(); table.escape()
        await table.finish(task)
    }

    /// 选区 OCR 靠它等松手：移动、改大小都不发 `changes`，只能现读。
    @Test func 拖动期间说正在拖_松手后目标已是新的() async throws {
        let task = try await table.open(), overlay = try #require(table.overlay), target = session.target
        #expect(!session.isDragging && target != nil)
        overlay.send(.down(CGPoint(x: 1400, y: 800))); overlay.send(.dragged(CGPoint(x: 1700, y: 900)))
        #expect(session.isDragging)
        overlay.send(.up); #expect(!session.isDragging && session.target != target)
        overlay.send(.down(CGPoint(x: 1500, y: 850))); overlay.send(.dragged(CGPoint(x: 1520, y: 860))); #expect(session.isDragging)   // 按在选区里是移动它
        table.escape(); #expect(!session.isDragging)
        table.escape(); #expect(await table.finish(task) == .failure(.cancelled) && !session.isDragging)
    }

    /// 拖动时卡与工具栏都藏着，这一下得看得出效果。
    @Test func 重新框选到一半按Esc_撤卡并放弃这次拖动_原选区还在() async throws {
        let task = try await table.open(), overlay = try #require(table.overlay)
        try await table.show()
        let target = session.target, version = session.version
        overlay.send(.down(CGPoint(x: 1400, y: 800))); overlay.send(.dragged(CGPoint(x: 2400, y: 1000)))   // 拖过了屏幕边
        table.layOut()
        #expect(table.container?.isHidden == true && overlay.scene.hint != nil && session.accessory != nil)
        table.escape(); table.layOut()
        #expect(holder.ends == 1 && session.accessory == nil && table.container?.isHidden == false && session.target == target)
        #expect(overlay.scene.selection == CGRect(x: 200, y: 200, width: 940, height: 100) && overlay.scene.hint == nil && overlay.scene.loupe == nil)
        overlay.send(.dragged(CGPoint(x: 1700, y: 900))); overlay.send(.up)     // 手还没松开，后面的都不算
        #expect(session.target == target && version.isCurrent)

        overlay.send(.down(CGPoint(x: 1400, y: 800))); overlay.send(.dragged(CGPoint(x: 1700, y: 900)))   // 没有卡时照旧取消
        table.escape()
        #expect(await table.finish(task) == .failure(.cancelled) && table.isClean)
    }

    // MARK: 撤卡

    enum Ending: CaseIterable { case nudge, redraw, sameButton, otherTool, copy, cancel, locked, displayGone, disabled }
    @Test(arguments: Ending.allCases) func 卡撤掉并通知_接收方不必自己撤(_ how: Ending) async throws {
        let task = try await table.open()
        try await table.show()
        let hung = try #require(table.container?.card), first = holder.slot
        var wasGone: Bool?
        holder.onEnd = { [table] in wasGone = wasGone ?? (hung.superview == nil && table.session?.accessory == nil) }
        switch how {
        case .nudge: table.press(125)
        case .redraw: table.select(CGRect(x: 700, y: 400, width: 100, height: 80))
        case .sameButton: table.click("reader.text")
        case .otherTool: table.click("reader.translate")
        case .copy: table.click("copy")
        case .cancel: table.click("cancel")
        case .locked: table.bench.events.send(.locked)
        case .displayGone: table.screens = []; table.bench.events.send(.displaysChanged)
        case .disabled: try await table.bench.runtime.disable(["test.reader"])
        }
        #expect(await eventually { holder.ends == 1 } && wasGone == true)
        first?.replace(card(), primary: nil); first?.closeSelection(); first?.detach()   // 迟到的都不算数
        switch how {
        case .nudge, .redraw, .sameButton, .disabled:
            #expect(table.lit.isEmpty && session.target != nil && isShown && session.accessory == nil)
            try await Task.sleep(for: .milliseconds(10))
            #expect(table.lit.isEmpty)                                           // 再点一次只是收起，不又识一遍
            table.escape()
        case .otherTool:
            #expect(await eventually { session.accessory == "reader.translate" && table.isReady } && table.lit == ["reader.translate"])
            table.escape(); table.escape()
        case .copy: _ = try await table.finish(task).get(); #expect(table.bench.clipboard.writes == [.image])
        case .cancel, .locked, .displayGone: break
        }
        let result = await table.finish(task)
        if how == .locked || how == .displayGone { #expect(result == .failure(.stale)) }
        #expect(table.isClean)
    }

    @Test func 点定的窗口关了_卡撤掉_回到选择() async throws {
        let window = WindowCandidate(window: .init(number: 11, processID: 1), frame: CGRect(x: 200, y: 200, width: 900, height: 200))
        table.capture.set { $0.windows = [window] }
        let task = try await table.open("capture.shot.window")
        table.overlay?.send(.down(CGPoint(x: 300, y: 300))); table.overlay?.send(.up)
        table.layOut()
        try await table.show()
        table.closed = [11]
        #expect(await eventually { holder.ends == 1 } && session.target == nil && session.accessory == nil && session.version.isCurrent)
        table.escape()
        await table.finish(task)
        #expect(table.isClean)
    }

    @Test func 听到卡撤掉就收选区_不会乱套() async throws {
        let task = try await table.open()
        try await table.show()
        holder.onEnd = { [table] in table.session?.close() }
        table.press(125)
        #expect(await table.finish(task) == .failure(.cancelled) && table.isClean && holder.ends == 1)
    }

    // MARK: 让开与收场

    @Test func 让开期间选区层不在_恢复后选区与卡都在原处() async throws {
        let task = try await table.open()
        try await table.show()
        let target = session.target, frame = table.container?.frame, hung = table.container?.card
        let back = try #require(holder.slot?.stepAside())
        #expect(!isShown && session.accessory == "reader.text" && session.version.isCurrent && holder.ends == 0)
        back(); back()
        table.layOut()
        #expect(isShown && session.target == target && table.container?.frame == frame && table.container?.card === hung && hung?.window != nil)
        table.enter()
        #expect(holder.pressed == 1)
        table.escape(); table.escape()
        await table.finish(task)
    }

    /// 确认框开着时写在工具栏里的话看不见，要走提示音与旁白；选区回来后也不留过时的话。
    @Test func 让开期间又触发截图_另行提醒_不写在看不见的工具栏上() async throws {
        let task = try await table.open(), note = "先完成这次截图"
        var said: [String] = []
        try #require(table.bench.instance(ShotComponent.self)).remind = { said.append($0) }
        try await table.show()
        let back = try #require(holder.slot?.stepAside())
        #expect(session.isAside)
        await #expect(throws: ActionError.cancelled) { try await table.bench.run("capture.shot.window", from: .hotkey) }
        #expect(said == [note] && table.bar?.status == nil && !isShown)          // 选区也没有被带回来压住确认框
        back()
        #expect(isShown && !session.isAside && table.bar?.status == nil && session.accessory == "reader.text")
        await #expect(throws: ActionError.cancelled) { try await table.bench.run("capture.shot.window", from: .hotkey) }
        #expect(said.count == 1 && table.bar?.status == .notice(note))           // 看得见时照旧写在工具栏里
        table.escape(); table.escape()
        await table.finish(task)
    }

    /// 确认框开着时接收方被停用，没有人来恢复。
    @Test func 让开期间停用接收方_选区自己回来() async throws {
        let task = try await table.open()
        try await table.show()
        let back = try #require(holder.slot?.stepAside())
        #expect(!isShown)
        try await table.bench.runtime.disable(["test.reader"])
        #expect(isShown && session.accessory == nil && holder.ends == 1)
        back()
        #expect(isShown)
        table.escape()
        await table.finish(task)
    }

    @Test func 收掉选区_截图按取消收场_账上为零() async throws {
        let task = try await table.open()
        try await table.show()
        let version = session.version
        holder.slot?.closeSelection()
        #expect(holder.ends == 1 && version.isClosed)
        #expect(await table.finish(task) == .failure(.cancelled) && table.isClean && table.bench.clipboard.writes.isEmpty && table.bench.failures.isEmpty)
        try await table.bench.runtime.disable(["test.reader", "capture.shot"])
    }

    // MARK: 只认当前选区

    /// 拿到一次真的交接，先不挂卡。
    private func caught() async throws -> (Invocation, Task<Result<Content, ActionError>, Never>) {
        var call: Invocation?
        Reader.script.perform = { got, _ throws(ActionError) in got.input.release(); call = got; return .empty }
        let task = try await table.open()
        table.click("reader.text")
        try #require(await eventually { call != nil && table.isReady })
        return (call!, task)
    }
    private func isRefused(_ call: Invocation) -> Bool {
        do throws(ActionError) { _ = try Reader.accessories!.attach(card(), for: call) {}; return false } catch { return error == .stale }
    }

    @Test func 旧选区发起的迟到调用_挂不到新选区上() async throws {
        let (call, first) = try await caught()
        table.escape()
        await table.finish(first)
        #expect(isRefused(call))                                                 // 没有选区开着
        let second = try await table.open()
        #expect(isRefused(call) && table.container?.card == nil && session.accessory == nil && table.lit.isEmpty)
        table.escape()
        await table.finish(second)
    }

    @Test func 同一个选区改选之后才来_挂不上() async throws {
        let (call, task) = try await caught()
        table.press(124); table.press(123)                                       // 挪回原处也不算同一次
        #expect(isRefused(call) && table.container?.card == nil && session.accessory == nil)
        // 改选后重新识别出来的那张，不能被迟到的顶掉。
        let current = Holder()
        try current.attach(for: Invocation(action: call.action, source: .selectionToolbar, version: session.version))
        #expect(isRefused(call) && current.ends == 0 && session.accessory == call.action && table.container?.card != nil)
        table.escape()
        table.escape()
        await table.finish(task)
    }

    @Test func 不是工具栏来的_没带版本的_别处的版本_都挂不上() async throws {
        let (call, task) = try await caught(), other = ContentSource()
        for bad in [Invocation(action: call.action, source: .editorToolbar, version: call.version), Invocation(action: call.action, source: .menu, version: call.version),
                    Invocation(action: call.action, source: .selectionToolbar), Invocation(action: call.action, source: .selectionToolbar, version: other.current)] {
            #expect(isRefused(bad) && table.container?.card == nil && session.accessory == nil)
        }
        #expect(!isRefused(call))                                                // 同一次、没改选，就挂得上
        try await table.bench.runtime.disable(["test.reader"])
        do throws(ActionError) { _ = try Reader.accessories!.attach(card(), for: call, primary: nil); Issue.record("停用后仍挂上了") } catch { #expect(error == .disabled("test.reader")) }
        table.escape()
        await table.finish(task)
    }

    @Test func 再挂一张顶掉前一张() async throws {
        let (call, task) = try await caught(), second = Holder()
        try holder.attach(for: call); try second.attach(for: call)
        #expect(holder.ends == 1 && second.ends == 0)
        holder.slot?.detach()                                                    // 前一张的凭据动不了后一张
        table.enter()
        #expect(second.pressed == 1 && holder.pressed == 0 && session.accessory == "reader.text")
        table.escape(); table.escape()
        await table.finish(task)
    }

    // MARK: 摆放（画板 LangRegionOcr）

    @Test func 卡在工具栏下方10点_左右与它对齐_撤掉后工具栏还原() async throws {
        let task = try await table.open(), container = try #require(table.container), bar = try #require(table.bar)
        let before = container.frame, order = table.buttons.map { $0.identifier!.rawValue }
        try await table.show()
        let plate = try #require(bar.arrangedSubviews.first), hung = try #require(container.card)
        #expect(container.frame == CGRect(x: 100, y: 164, width: 470, height: 44 + 10 + 122))
        #expect(container.convert(plate.bounds, from: plate) == CGRect(x: 0, y: 122 + 10, width: 470, height: 44) && hung.frame == CGRect(x: 0, y: 0, width: 470, height: 122))
        #expect(container.subviews.count == 2)                                    // 卡自带底板，没有再垫
        // 放宽多出来的空在最后一个工具与「取消」之间，「复制图片」贴右边。
        let copy = try #require(table.button("copy")), last = try #require(table.button("retake5")), cancel = try #require(table.button("cancel"))
        func x(_ view: NSView) -> CGRect { container.convert(view.bounds, from: view) }
        #expect(x(copy).maxX == 464 && x(cancel).minX - x(last).maxX > 20 && table.buttons.map { $0.identifier!.rawValue } == order)
        table.escape(); table.layOut()
        #expect(container.frame == before)
        table.escape()
        await table.finish(task)
    }

    @Test func 卡比工具栏窄时工具栏不缩_长高后整组换到放得下的一侧() async throws {
        let task = try await table.open(), container = try #require(table.container), natural = container.frame.width
        table.select(CGRect(x: 300, y: 400, width: 200, height: 40))
        Reader.script.perform = { [holder] call, _ throws(ActionError) in try holder.attach(card(120, 60), for: call); return .empty }
        try await table.show()
        #expect(container.frame.width >= natural && container.card?.frame.width == 120 && container.frame.origin == CGPoint(x: 300, y: 454))
        holder.slot?.replace(card(300, 200), primary: nil)
        table.layOut()
        #expect(container.frame.maxY == 400 - 14 && container.frame.height == 254 && container.frame.minX == 300)
        table.escape(); table.escape()
        await table.finish(task)
    }

    /// 键盘停在图标上时写在旁边的名称。
    private var plate: NSView? { table.bar?.subviews.first { $0 is FloatingPlate && !($0 is FloatingBar) && !$0.isHidden } }
    /// 用 Tab 走一圈，名称牌每次都看得见、不碰到卡。返回停过几个图标。
    private func walk() throws -> Int {
        let overlay = try #require(table.overlay), container = try #require(table.container), hung = try #require(container.card)
        var icons = 0
        for _ in container.controls {
            table.press(48, "\t"); table.layOut()
            guard let button = session.stages[0].panel.firstResponder as? ToolButton, button.identifier?.rawValue != "copy" else { #expect(plate == nil); continue }
            icons += 1
            let plate = try #require(plate), place = overlay.convert(plate.bounds, from: plate)
            #expect(!place.intersects(overlay.convert(hung.bounds, from: hung)) && overlay.bounds.contains(place), "\(button.toolTip ?? "")")
        }
        table.press(48, "\t")
        return icons
    }
    @Test func 挂着卡时用Tab走到图标_名称牌不被卡盖住() async throws {
        let task = try await table.open()
        try await table.show()
        let icons = try walk()
        #expect(icons >= 4)
        table.bar?.status = .notice("先完成这次截图")                              // 多一条浮条，它的「收起」也是图标
        table.layOut()
        #expect(try walk() == icons + 1)
        table.bar?.status = nil
        // 整组被挤到屏幕最上面，上方不够高。
        table.escape()
        table.select(CGRect(x: 600, y: 210, width: 300, height: 370))
        try await table.show()
        #expect(try #require(table.container).frame.minY < 38)
        #expect(try walk() == icons)
        table.escape(); table.escape()
        await table.finish(task)
    }

    @Test func 不带底板的卡替它垫一块_四周留6点_卡里的按钮用Tab走得到() async throws {
        let task = try await table.open(), stack = NSStackView(views: [FloatingBarButton("复制文字") {}])
        Reader.script.perform = { [holder] call, _ throws(ActionError) in try holder.attach(stack, for: call); return .empty }
        try await table.show()
        let container = try #require(table.container)
        #expect(container.subviews.count == 3 && container.subviews[1] is FloatingPlate && stack.frame.origin == CGPoint(x: 6, y: 6))
        #expect(container.controls.last === stack.views[0])
        for _ in container.controls { table.press(48, "\t") }
        #expect(table.session?.stages[0].panel.firstResponder === stack.views[0])
        table.enter()
        #expect(holder.pressed == 1)
        table.escape()                                                           // 焦点所在的卡没了，按键仍然有效
        table.escape()
        #expect(await table.finish(task) == .failure(.cancelled))
    }
} }

/// 别的组件的测试只用替身，它的规矩要与上面一致。
extension 附属卡 { @MainActor @Suite struct 选区替身 {
    let bench: Bench, selection: FakeSelection, holder = Holder()
    init() {
        Reader.script = Script(); Reader.accessories = nil
        bench = Bench(ShotComponent.self, Reader.self); selection = bench.addSelection()
        Reader.script.perform = { [holder] call, _ throws(ActionError) in try holder.attach(for: call); return .empty }
    }
    func open() async throws -> Task<Result<Content, ActionError>, Never> {
        let task = try bench.router.start(Invocation(action: "capture.shot.region", source: .menu))
        try #require(await eventually { selection.toolbar != nil })
        selection.select()
        return task
    }
    func finish(_ task: Task<Result<Content, ActionError>, Never>) async -> Result<Content, ActionError> {
        if !(await eventually { !bench.router.sessions.contains { $0.component == "capture.shot" } }) { Issue.record("截图没有收场"); selection.close() }
        return await task.value
    }
    func show() async throws {
        selection.click("reader.text")
        try #require(await eventually { selection.accessory == "reader.text" && (selection.toolbar as? ShotToolbar)?.isBusy == false })
    }

    @Test func 回车_Esc_让开_收选区() async throws {
        let task = try await open()
        try await show()
        #expect(holder.call?.version == selection.version && selection.card != nil && (selection.toolbar as? ShotToolbar)?.lit == "reader.text")
        selection.pressReturn()
        #expect(holder.pressed == 1 && bench.clipboard.writes.isEmpty)
        let back = try #require(holder.slot?.stepAside())
        #expect(selection.isAside)
        back()
        #expect(!selection.isAside)
        selection.pressEscape()
        #expect(holder.ends == 1 && selection.card == nil && selection.isOpen)
        try await show()
        holder.slot?.closeSelection()
        #expect(await finish(task) == .failure(.cancelled) && !selection.isOpen && bench.ledger.entries().isEmpty && selection.version.isClosed)
    }

    @Test func 改选_窗口关闭_断屏_停用都撤卡() async throws {
        let task = try await open()
        try await show()
        let version = selection.version
        selection.select()                                                       // 还是那一块，不算改选
        #expect(version.isCurrent && holder.ends == 0)
        selection.select(.region(CGRect(x: 0, y: 0, width: 60, height: 40), on: FakeSelection.display))
        #expect(!version.isCurrent && holder.ends == 1)
        let late = Invocation(action: "reader.text", source: .selectionToolbar, version: version)
        #expect(throws: ActionError.stale) { _ = try Reader.accessories!.attach(card(), for: late, primary: nil) }
        try await show(); selection.closeWindow()
        #expect(holder.ends == 2)
        selection.select(); try await show()
        try await bench.runtime.disable(["test.reader"])
        #expect(holder.ends == 3 && selection.card == nil && selection.isOpen)
        try bench.runtime.enable(["test.reader"])
        try await show(); selection.loseDisplay()
        #expect(await finish(task) == .failure(.stale) && holder.ends == 4 && selection.version.isClosed)
    }
} }
