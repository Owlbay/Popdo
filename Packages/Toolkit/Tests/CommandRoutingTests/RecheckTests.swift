import CommandRouting
import Contracts
import Testing
import ToolkitTestSupport

/// 等待授权期间可能发生的变化。
enum Change: CaseIterable {
    case targetGone, contentEdited, disabled, reopened, capabilityLost, permissionRevoked
    var expected: ActionError {
        switch self {
        case .targetGone, .contentEdited: .stale
        case .disabled, .reopened: .disabled("test.alpha")
        case .capabilityLost: .missing("engine")
        case .permissionRevoked: .needsPermission(.screenCapture)
        }
    }
}

extension 命令路由 {
    @Test(arguments: Change.allCases) func 等待授权期间条件变了就不执行(_ change: Change) async throws {
        var runs = 0
        Alpha.script.perform = { _, _ in runs += 1; return .empty }
        let canvas = ContentSource()
        bench.permissions.granted = []
        bench.permissions.onRequest = { [bench] permission in
            guard permission == .accessibility else { return true }        // 第一项先给，第二项的窗开着时才变化
            switch change {
            case .targetGone: bench.targetIsCurrent = false
            case .contentEdited: canvas.advance()
            case .disabled: bench.host.disable("test.alpha")
            case .reopened: bench.host.disable("test.alpha"); bench.host.enable("test.alpha")
            case .capabilityLost: bench.host.disable("test.engine")
            case .permissionRevoked: bench.permissions.granted.remove(.screenCapture)
            }
            return true
        }
        let task = try bench.router.start(Invocation(action: "alpha.guarded", source: .menu, input: .text("字"), version: canvas.current, target: screen))
        #expect(await task.value == .failure(change.expected))
        #expect(runs == 0 && bench.router.sessions.isEmpty && bench.failures == [change.expected])
        #expect(bench.permissions.asked == [.screenCapture, .accessibility])
    }

    @Test func 条件都没变时授权后照常执行() async throws {
        var received: ScreenTarget?
        Alpha.script.perform = { call, _ in received = call.target; return call.input }
        bench.permissions.granted = []
        bench.permissions.onRequest = { _ in true }
        let task = try bench.router.start(Invocation(action: "alpha.guarded", source: .menu, input: .text("字"), version: ContentSource().current, target: screen))
        #expect(await task.value == .success(.text("字")) && received == screen && bench.failures.isEmpty)
    }

    // MARK: 授权说明与失败提示只弹一个

    @Test func 刚拒绝过的授权不再提示一次_执行中才发现缺权限仍要提示() async throws {
        bench.permissions.granted = []
        await #expect(throws: ActionError.needsPermission(.screenCapture)) { try await bench.run("alpha.shoot") }
        #expect(bench.permissions.asked == [.screenCapture] && bench.failures.isEmpty)
        bench.permissions.granted = [.screenCapture]
        Alpha.script.perform = { _, _ throws(ActionError) in throw .needsPermission(.screenCapture) }
        await #expect(throws: ActionError.needsPermission(.screenCapture)) { try await bench.run("alpha.shoot") }
        #expect(bench.failures == [.needsPermission(.screenCapture)])
    }

    @Test func 交接时拒绝授权_发起方原样抛回也不再提示() async throws {
        bench.permissions.granted = []
        Engine.script.perform = { [bench, screen] _, _ throws(ActionError) in
            try await bench.instance(Engine.self)!.handoff.perform("alpha.guarded", at: .selectionToolbar, input: .text("字"), version: nil, target: screen)
        }
        await #expect(throws: ActionError.needsPermission(.screenCapture)) { try await bench.run("engine.make") }
        #expect(bench.permissions.asked == [.screenCapture] && bench.failures.isEmpty)
    }

    /// 一个已经开始、放行后以缺少录屏权限中断的录制。
    func startFailing(_ action: ActionID, _ script: Script, _ gate: Gate) async throws -> Task<Result<Content, ActionError>, Never> {
        script.perform = { call, _ throws(ActionError) in
            call.report(SessionStatus("录制中")); await gate.wait(); throw .needsPermission(.screenCapture)
        }
        let task = try bench.router.start(Invocation(action: action, source: .menu))
        #expect(await eventually { gate.arrivals == 1 })
        return task
    }

    @Test func 拒绝一次授权_不影响在途的无关会话提示同一权限() async throws {
        bench.permissions.granted = []
        let recording = try await startFailing("alpha.record", Alpha.script, gate)
        await #expect(throws: ActionError.needsPermission(.screenCapture)) { try await bench.run("alpha.shoot") }   // 同一组件
        #expect(bench.failures.isEmpty)
        gate.open()
        #expect(await recording.value == .failure(.needsPermission(.screenCapture)) && bench.failures == [.needsPermission(.screenCapture)])
    }

    @Test func 交接链上每一层都不重复提示_链外的照常() async throws {
        bench.permissions.granted = []
        // 甲（在途，无关）；引擎交给甲的另一个动作，甲再交回引擎去授权。
        let unrelated = try await startFailing("alpha.record", Alpha.script, gate)
        let alpha = bench.router.handoff(for: Owner(component: "test.alpha", ledger: bench.ledger))
        let engine = bench.router.handoff(for: Owner(component: "test.engine", ledger: bench.ledger))
        Alpha.script.perform = { _, _ throws(ActionError) in
            try await alpha.perform("engine.shoot", at: .selectionToolbar, input: .empty, version: nil, target: nil)
        }
        Engine.script.perform = { _, _ throws(ActionError) in
            try await engine.perform("alpha.go", at: .selectionToolbar, input: .empty, version: nil, target: nil)
        }
        await #expect(throws: ActionError.needsPermission(.screenCapture)) { try await bench.run("engine.make") }
        #expect(bench.permissions.asked == [.screenCapture] && bench.failures.isEmpty)
        gate.open()
        #expect(await unrelated.value == .failure(.needsPermission(.screenCapture)) && bench.failures == [.needsPermission(.screenCapture)])
    }

    @Test func 交接时拒绝的是别的权限_自己缺的权限仍要提示() async throws {
        bench.permissions.granted = []
        Engine.script.perform = { [bench] _, _ throws(ActionError) in
            _ = try? await bench.instance(Engine.self)!.handoff.perform("alpha.guarded", at: .selectionToolbar, input: .text("字"), version: nil, target: nil)
            throw .needsPermission(.microphone)
        }
        await #expect(throws: ActionError.needsPermission(.microphone)) { try await bench.run("engine.make") }
        #expect(bench.permissions.asked == [.screenCapture] && bench.failures == [.needsPermission(.microphone)])
    }

    // MARK: 停止

    @Test func 预览里的结束不算数_开始后再结束必须送达() async throws {
        var report: (@MainActor @Sendable (SessionStatus) -> Void)?
        Alpha.script.perform = { [gate] call, _ in report = call.report; await gate.wait(); return .empty }
        let call = Invocation(action: "alpha.record", source: .hotkey), task = try bench.router.start(call)
        #expect(await eventually { gate.arrivals == 1 })
        bench.router.control(.finish, session: call.id)                   // 组件此时没有可结束的内容，不理会
        #expect(Alpha.script.controls == [.finish] && bench.router.sessions.first?.isFinishing == false)
        report?(SessionStatus("录制中"))
        bench.router.control(.pause, session: call.id)
        _ = try bench.router.start(Invocation(action: "alpha.stop", source: .menu))
        #expect(Alpha.script.controls == [.finish, .pause, .finish] && bench.router.sessions.first?.isFinishing == true)
        report?(SessionStatus("正在导出"))
        #expect(bench.router.sessions.first?.isFinishing == true)
        gate.open(); _ = await task.value
    }

    /// 一个等到「结束」或取消才返回的录制。
    func startRecording(from entry: EntryID, _ triggered: Gate) throws -> (id: InvocationID, task: Task<Result<Content, ActionError>, Never>) {
        Alpha.script.perform = { call, _ in call.report(SessionStatus("录制中")); await triggered.wait(); return .text("已保存") }
        let call = Invocation(action: "alpha.record", source: entry)
        return (call.id, try bench.router.start(call))
    }

    @Test(arguments: [EntryID.menu, .search, .hotkey]) func 任何入口都能停止别处发起的录制(_ entry: EntryID) async throws {
        let (_, task) = try startRecording(from: .menu, gate)
        #expect(await eventually { bench.router.sessions.first?.status == SessionStatus("录制中") })
        _ = try await bench.router.start(Invocation(action: "alpha.stop", source: entry)).value.get()
        #expect(Alpha.script.controls == [.finish])
        gate.open()
        #expect(await task.value == .success(.text("已保存")))
    }

    @Test func 重复结束只送达一次_之后仍可取消() async throws {
        let (id, task) = try startRecording(from: .hotkey, gate)
        #expect(await eventually { gate.arrivals == 1 })
        bench.router.control(.finish, session: id)                        // 控制条
        _ = try bench.router.start(Invocation(action: "alpha.stop", source: .menu))
        bench.router.control(.pause, session: id)                         // 已在收尾，暂停没有意义
        #expect(Alpha.script.controls == [.finish])
        bench.router.control(.reveal, session: id)
        #expect(Alpha.script.controls == [.finish, .reveal])
        bench.router.cancel(id); #expect(task.isCancelled)
        gate.open(); _ = await task.value
        // 下一次录制重新计。
        let next = Gate(), (newID, newTask) = try startRecording(from: .hotkey, next)
        #expect(await eventually { next.arrivals == 1 })
        bench.router.control(.finish, session: id); bench.router.cancel(id)   // 旧编号
        #expect(Alpha.script.controls == [.finish, .reveal] && !newTask.isCancelled)
        bench.router.control(.finish, session: newID)
        #expect(Alpha.script.controls == [.finish, .reveal, .finish])
        next.open(); _ = await newTask.value
    }

    /// 从浮条停、时长到上限、锁屏：停是组件自己停的，路由没有发过「结束」。
    @Test func 组件自己报告收尾_不再送结束与暂停_仍可取消() async throws {
        let go = Gate(), end = Gate()
        Alpha.script.perform = { call, _ in
            call.report(SessionStatus("录制中")); await go.wait()
            call.report(SessionStatus("正在整理", isFinishing: true))
            call.report(SessionStatus("快好了"))                            // 漏带也不变回去
            await end.wait(); return .empty
        }
        let call = Invocation(action: "alpha.record", source: .menu), task = try bench.router.start(call)
        #expect(await eventually { go.arrivals == 1 } && bench.router.sessions.first?.isFinishing == false)
        go.open()
        #expect(await eventually { end.arrivals == 1 })
        #expect(bench.router.sessions.first?.isFinishing == true && bench.router.sessions.first?.status == SessionStatus("快好了"))
        bench.router.control(.finish, session: call.id); bench.router.control(.pause, session: call.id)
        _ = try bench.router.start(Invocation(action: "alpha.stop", source: .menu))
        #expect(Alpha.script.controls.isEmpty)
        bench.router.cancel(call.id); #expect(task.isCancelled)
        end.open(); _ = await task.value
    }

    /// 没录到、重新录，用的还是同一次调用。
    @Test(arguments: [true, false], [true, false]) func 重新起了计时才退出收尾_暂停继续停止重新有效(_ isStoppedByRouter: Bool, _ isMarked: Bool) async throws {
        var report: (@MainActor @Sendable (SessionStatus) -> Void)?
        Alpha.script.perform = { [gate] call, _ in report = call.report; await gate.wait(); return .empty }
        let call = Invocation(action: "alpha.record", source: .menu), task = try bench.router.start(call), began = ContinuousClock.now
        #expect(await eventually { gate.arrivals == 1 })
        var isFinishing: Bool? { bench.router.sessions.first?.isFinishing }
        let running = SessionStatus("", clock: SessionClock(runningSince: began)), wrapping = SessionStatus("正在生成视频", clock: SessionClock(elapsed: .seconds(3)), isFinishing: isMarked)
        report?(running)
        if isStoppedByRouter { bench.router.control(.finish, session: call.id) }
        report?(running)                                                  // 停止送出之后才到的旧状态
        #expect(isFinishing == isStoppedByRouter)
        report?(wrapping)
        #expect(isFinishing == true)
        // 迟到的旧状态整条不要；漏带时钟、又报一次收尾，都还是收尾。
        let late = [running, SessionStatus("", paused: true, clock: SessionClock(elapsed: .seconds(2)))]
        for status in late { report?(status); #expect(isFinishing == true && bench.router.sessions.first?.status == wrapping) }
        for status in [SessionStatus("快好了"), wrapping, SessionStatus("快好了", clock: SessionClock(runningSince: .now), isFinishing: true)] + late { report?(status); #expect(isFinishing == true) }
        let sent = Alpha.script.controls
        for control in [SessionControl.finish, .pause, .finish] { bench.router.control(control, session: call.id) }
        #expect(Alpha.script.controls == sent)

        for _ in 0..<2 {                                                  // 再来几遍都一样
            report?(SessionStatus("", clock: SessionClock(runningSince: .now)))
            #expect(isFinishing == false && bench.router.sessions.first?.isUnderway == true)
            let before = Alpha.script.controls.count
            bench.router.control(.pause, session: call.id)
            _ = try bench.router.start(Invocation(action: "alpha.stop", source: .menu))
            _ = try bench.router.start(Invocation(action: "alpha.stop", source: .hotkey))   // 重复按停止只送一次
            #expect(Alpha.script.controls.dropFirst(before) == [.pause, .finish] && isFinishing == true)
            report?(wrapping)
        }
        // 收尾时停用：取消送到，之后的报告不再理会。
        bench.host.disable("test.alpha")
        let draining = Task { await bench.router.drain("test.alpha") }
        #expect(await eventually { task.isCancelled })
        report?(SessionStatus("", clock: SessionClock(runningSince: .now)))
        #expect(isFinishing == true)
        gate.open(); _ = await task.value; await draining.value
        #expect(bench.router.sessions.isEmpty)
    }

    /// 长截图不报计时，重来的那一遍靠标记说明。
    @Test(arguments: [true, false]) func 说明是重来的才退出收尾_不必有计时(_ isStoppedByRouter: Bool) async throws {
        var report: (@MainActor @Sendable (SessionStatus) -> Void)?
        Alpha.script.perform = { [gate] call, _ in report = call.report; await gate.wait(); return .empty }
        let call = Invocation(action: "alpha.record", source: .menu), task = try bench.router.start(call)
        #expect(await eventually { gate.arrivals == 1 })
        var session: Session? { bench.router.sessions.first }
        let running = SessionStatus("360 × 600"), wrapping = SessionStatus("正在拼接", isFinishing: true)
        for _ in 0..<2 {                                                  // 再来几遍都一样
            report?(running)
            if isStoppedByRouter { bench.router.control(.finish, session: call.id) } else { report?(wrapping) }
            // 没带标记的照旧只进不出；两个标记都带、带着停住的时钟，都按收尾算。
            for status in [running, wrapping, SessionStatus("", isFinishing: true, isRestart: true), SessionStatus("", clock: SessionClock(elapsed: .seconds(1)), isRestart: true)] {
                report?(status); #expect(session?.isFinishing == true && session?.isUnderway == false)
            }
            let sent = Alpha.script.controls.count
            for control in [SessionControl.finish, .pause] { bench.router.control(control, session: call.id) }
            #expect(Alpha.script.controls.count == sent)

            report?(SessionStatus("360 × 600", isRestart: true))
            #expect(session?.isFinishing == false && session?.isUnderway == true)
            report?(running)                                              // 之后不带也不变回去
            #expect(session?.isUnderway == true)
            bench.router.control(.pause, session: call.id)
            for entry in [EntryID.menu, .hotkey] { _ = try bench.router.start(Invocation(action: "alpha.stop", source: entry)) }   // 重复按只送一次
            #expect(Alpha.script.controls.dropFirst(sent) == [.pause, .finish] && session?.isFinishing == true)
            report?(SessionStatus("360 × 900")); #expect(session?.isFinishing == true)   // 按过之后才到的旧状态
            report?(SessionStatus("360 × 600", isRestart: true))
        }
        gate.open(); _ = await task.value
    }

    @Test func 松手早于开始按取消处理_不会留下停不掉的会话() async throws {
        var runs = 0
        Alpha.script.perform = { _, _ in runs += 1; return .empty }
        let call = Invocation(action: "alpha.record", source: .hotkey), task = try bench.router.start(call)
        bench.router.control(.finish, session: call.id)
        #expect(await task.value == .failure(.cancelled) && runs == 0 && Alpha.script.controls.isEmpty && bench.router.sessions.isEmpty)
    }

    @Test func 不支持的控制与迟到的报告都不起作用() async throws {
        var late: (@MainActor @Sendable (SessionStatus) -> Void)?
        Alpha.script.perform = { [gate] call, _ in late = call.report; await gate.wait(); return .empty }
        let call = Invocation(action: "alpha.record", source: .menu), task = try bench.router.start(call)
        #expect(await eventually { gate.arrivals == 1 })
        bench.router.control(.resume, session: call.id); #expect(Alpha.script.controls.isEmpty)
        bench.host.disable("test.alpha")
        late?(SessionStatus("停用后")); #expect(bench.router.sessions.first?.status == nil)
        gate.open(); _ = await task.value
        late?(SessionStatus("结束后")); #expect(bench.router.sessions.isEmpty)
    }
}
