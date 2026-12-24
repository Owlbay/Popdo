import Contracts
import CoreGraphics
import Synchronization

/// 拖动吸附松手到执行之间记下的事：放到指针所在的屏，还原点是拖动之前的位置。
struct PendingDrop: Equatable, Sendable {
    var window: ScreenTarget.Window, display: Display, before: CGRect
}

/// 一次布局的结果。`frame` 是窗口此刻的位置，提示贴着它。
struct LayoutReport: Equatable, Sendable {
    enum Ending: Equatable, Sendable {
        case done
        /// 本来就在那里。
        case unchanged
        /// 改了，但应用没有完全照做；或只差大小没做到。
        case limited
        case partlyRestored(positionIsBack: Bool)
        case nothingToRestore
        /// 操作前的那块屏已经断开。
        case displayGone
        case sizeFixed, immovable, noWindow
    }
    var ending: Ending, frame: CGRect
    var record = RestoreBook.Change.keep
    var cycle: SizeCycle?
    /// 有还原记录的窗口里还在的。
    var alive: Set<ScreenTarget.Window> = []
}

/// 唯一改窗口的地方。同一时刻只跑一个；等着的最多一个，新来的顶掉它——快速连按时中间那步没必要真做，窗口也不会收到交叠的写入。
@MainActor final class LayoutEngine {
    private(set) var book = RestoreBook(), cycle: SizeCycle?
    var environment: LayoutEnvironment
    private let owner: Owner
    private var ticket = 0, running: Task<Result<LayoutReport, ActionError>, Never>?
    private var isBusy = false, waiters: [CheckedContinuation<Void, Never>] = []

    init(owner: Owner, environment: LayoutEnvironment) { self.owner = owner; self.environment = environment }

    /// - Parameter settings: 轮到它时才读。
    func apply(_ action: LayoutAction, to window: ScreenTarget.Window, drop: PendingDrop? = nil,
               settings: @MainActor () -> LayoutSettings) async throws(ActionError) -> LayoutReport {
        try await takeTurn()
        defer { isBusy = false; wake() }
        let job = Job(action: action, window: window, settings: settings(), displays: environment.displays.layout(), pointer: environment.displays.pointer,
                      drop: drop, record: book[window], cycle: cycle, known: book.windows)
        // 写到一半被取消也要读回并留下还原点，所以不取消这个任务，只叫它别再写。
        let stop = StopFlag(), owner = owner, system = environment.windows
        let task = Task { [weak self] () -> Result<LayoutReport, ActionError> in
            do throws(ActionError) {
                return .success(try await owner.run("排窗", work: { try job.carryOut(on: system) { stop.isSet } }, commit: { self?.keep($0, of: window); return $0 }))
            } catch { return .failure(error) }
        }
        running = task
        let result = await withTaskCancellationHandler { await task.value } onCancel: { stop.set() }
        if Task.isCancelled { throw .cancelled }
        return try result.get()
    }
    private func keep(_ report: LayoutReport, of window: ScreenTarget.Window) {
        book.keep(only: report.alive)
        book.apply(report.record, to: window)
        cycle = report.cycle
    }
    /// 等正在跑的那一个结束，清掉全部记录。不动任何窗口。
    func finish() async {
        _ = await running?.value
        running = nil; cycle = nil; book = RestoreBook()
    }

    private func takeTurn() async throws(ActionError) {
        ticket += 1
        let mine = ticket
        wake()   // 叫醒还等着的那个，它会发现自己被顶掉
        while isBusy {
            if Task.isCancelled { throw .cancelled }
            await withTaskCancellationHandler { await withCheckedContinuation { waiters.append($0) } } onCancel: { Task { @MainActor [weak self] in self?.wake() } }
            if mine != ticket { throw .cancelled }
        }
        if Task.isCancelled { throw .cancelled }
        try owner.checkActive()
        isBusy = true
    }
    private func wake() { let all = waiters; waiters = []; all.forEach { $0.resume() } }

    private final class StopFlag: Sendable {
        private let flag = Mutex(false)
        var isSet: Bool { flag.withLock { $0 } }
        func set() { flag.withLock { $0 = true } }
    }
}

/// 一次布局要用的全部输入，在主线程备好；之后只在后台读写窗口。
private struct Job: Sendable {
    let action: LayoutAction, window: ScreenTarget.Window
    let settings: LayoutSettings, displays: DisplayLayout, pointer: CGPoint
    let drop: PendingDrop?, record: RestoreBook.Record?, cycle: SizeCycle?, known: Set<ScreenTarget.Window>

    func carryOut(on system: any WindowSystem, stop: @Sendable () -> Bool) throws(ActionError) -> LayoutReport {
        // 排队期间窗口可能关了。编号会被复用，所以连进程一起核对，绝不改动别的窗口（WIN-03）。
        guard let listed = system.info(window) else { throw .stale }
        var report = LayoutReport(ending: .noWindow, frame: listed.frame)
        if !known.isEmpty { report.alive = system.existing(known) }
        do throws(WindowFault) {
            let traits = try system.inspect(window, timeout: 1)
            report.frame = traits.frame
            switch Targeting.inspect(traits, displays: displays) {
            case .notAWindow: return report
            case .immovable: report.ending = .immovable; return report
            case .sizeFixed where action.needsResizing: report.ending = .sizeFixed; return report
            case .sizeFixed, .movable: break
            }
            if action == .restore { try restore(&report, canResize: traits.canResize, on: system, stop: stop) } else { try arrange(&report, on: system, stop: stop) }
        } catch {
            if error == .untrusted { throw .needsPermission(.accessibility) }
            report.ending = .immovable
        }
        return report
    }

    private func arrange(_ report: inout LayoutReport, on system: any WindowSystem, stop: @Sendable () -> Bool) throws(WindowFault) {
        let current = report.frame, before = drop?.before ?? current
        guard let display = drop?.display ?? displays.current(for: current, pointer: pointer) else { return }
        let step = settings.cycleSizes && drop == nil ? SizeCycle.step(after: cycle, action, window: window, displayUUID: display.uuid, current: current) : 0
        guard let target = Geometry.target(for: action, current: current, on: display, settings: settings, step: step) else { return }
        report.ending = .unchanged
        if !target.isClose(to: current) {
            var (landed, isSure) = try place(target, from: current, resize: action.needsResizing, on: system, stop: stop)
            report.frame = landed
            // 应用撑大了自己，标题栏可能到了够不着的地方。只补一次位置，不反复强改（WIN-13）。
            if isSure, !landed.isClose(to: target), Geometry.isOutOfReach(landed, in: display.visible), !stop(),
               let moved = try? place(Geometry.shifted(landed, into: display.visible), from: landed, resize: false, on: system, stop: stop) {
                (report.frame, isSure) = moved
            }
            let hasChanged = !report.frame.isClose(to: current)
            if !isSure || hasChanged && !report.frame.isClose(to: before), let home = displays.current(for: before, pointer: pointer) {
                report.record = .set(isSure ? .init(displayUUID: home.uuid, before: before, after: report.frame)
                    : .init(displayUUID: home.uuid, before: before, after: current, unanswered: record?.settled(at: current).map { [$0] } ?? []))
            }
            // 位置已经在那里、或写进去过又被补位挪回来，都是只差大小；一点没动才是不让动。
            let onlySizeRefused = isSure && (!landed.isClose(to: current) || current.origin.isClose(to: target.origin))
            report.ending = report.frame.isClose(to: target) ? .done : hasChanged || onlySizeRefused ? .limited : .immovable
            if !isSure { return }   // 不知道最后停在哪里，连按从头来
        }
        // 吸附不算连按的第一下，也断开之前的。
        if action.isHalf, settings.cycleSizes, drop == nil { report.cycle = SizeCycle(window: window, action: action, displayUUID: display.uuid, frame: report.frame, step: step) }
    }

    private func restore(_ report: inout LayoutReport, canResize: Bool, on system: any WindowSystem, stop: @Sendable () -> Bool) throws(WindowFault) {
        report.ending = .nothingToRestore
        guard let record else { return }
        let current = report.frame, settled = record.settled(at: current)
        guard displays.displays.contains(where: { $0.uuid == (settled ?? record).displayUUID }) else { report.ending = .displayGone; return }
        guard var record = settled else {
            // 用户自己挪过：不把他摆好的位置冲掉。还停在写之前的位置时留着，对方可能稍后才照做。
            if !current.isClose(to: record.after) { report.record = .drop }
            return
        }
        let (landed, isSure) = try place(record.before, from: current, resize: canResize, on: system, stop: stop)
        report.frame = landed
        if landed.isClose(to: record.before) { report.record = .drop; report.ending = .done; return }
        // 没全还原就留着，可以重试；记下现在的位置，免得下次被当成用户挪过。
        if isSure { record.after = landed } else { record = .init(displayUUID: record.displayUUID, before: record.before, after: current, unanswered: [record]) }
        report.record = .set(record)
        let positionIsBack = landed.origin.isClose(to: record.before.origin)
        report.ending = !isSure || positionIsBack || !landed.isClose(to: current) ? .partlyRestored(positionIsBack: positionIsBack) : .immovable
    }

    /// 写入并得到窗口此刻的位置。读不回来时改问窗口列表，它不用等对方；`isSure` 为假是说对方可能稍后才照做，现在的位置不算数。
    private func place(_ rect: CGRect, from current: CGRect, resize: Bool, on system: any WindowSystem, stop: @Sendable () -> Bool) throws(WindowFault) -> (frame: CGRect, isSure: Bool) {
        do throws(WindowFault) { return (try system.place(window, rect, resize: resize, stop: stop), true) } catch {
            guard error == .unconfirmed else { throw error }
            let frame = system.info(window)?.frame ?? current
            return (frame, frame.isClose(to: rect))
        }
    }
}
