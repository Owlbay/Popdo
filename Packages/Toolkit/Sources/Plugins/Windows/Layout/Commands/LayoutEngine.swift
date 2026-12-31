import Contracts
import CoreGraphics
import Synchronization
import Words

/// 拖动吸附松手到执行之间记下的事：放到指针所在的屏，还原点是拖动之前的位置。
struct PendingDrop: Equatable, Sendable {
    var window: ScreenTarget.Window, display: Display, before: CGRect
}

/// 一次布局的结果。`frame` 是窗口此刻的位置，提示贴着它。
struct LayoutReport: Equatable, Sendable {
    enum Ending: Equatable, Sendable {
        /// 改了。应用有最小尺寸等、没完全照做，或只差大小没做到，也算。
        case done
        /// 本来就在那里。
        case unchanged
        case partlyRestored(positionIsBack: Bool)
        case nothingToRestore
        /// 操作前的那块屏已经断开；窗口没有动，记录还在，等用户决定。
        case displayGone
        case sizeFixed, immovable, noWindow
    }
    var ending: Ending, frame: CGRect
    var record = RestoreBook.Change.keep
    var cycle: SizeCycle?
    /// 有还原记录的窗口里还在的。
    var alive: Set<ScreenTarget.Window> = []
    /// 中途叫停了，窗口停在半路。
    var isStopped = false
}

/// 唯一改窗口的地方。同一时刻只跑一个；等着的最多一个，新来的顶掉它——快速连按时中间那步没必要真做，窗口也不会收到交叠的写入。
@MainActor final class LayoutEngine {
    private(set) var book = RestoreBook(), cycle: SizeCycle?
    var environment: LayoutEnvironment
    private let owner: Owner
    private var ticket = 0, running: Task<Result<LayoutReport, ActionError>, Never>?
    private var moving: (window: ScreenTarget.Window, action: LayoutAction, stop: StopFlag)?
    private var interrupted: ScreenTarget.Window?
    private var isBusy = false, waiters: [CheckedContinuation<Void, Never>] = []

    init(owner: Owner, environment: LayoutEnvironment) { self.owner = owner; self.environment = environment }

    /// - Parameter gone: 原来的屏断开了、用户答应放到现在这块屏上的那条记录。
    /// - Parameter settings: 轮到它时才读。
    func apply(_ action: LayoutAction, to window: ScreenTarget.Window, drop: PendingDrop? = nil, accepting gone: RestoreBook.Record? = nil,
               settings: @MainActor () -> LayoutSettings) async throws(ActionError) -> LayoutReport {
        // 同一扇窗口转向时让在途动画停在当前帧，等读回后再接手。同一个键连按仍然按原规则切换大小。
        // 从当前大小或位置推算的动作等它落位：拿中间帧去算，结果就不对了。
        if let moving, moving.window == window, moving.action != action, action.ignoresCurrentFrame { moving.stop.redirect(to: action) }
        try await takeTurn()
        defer { moving = nil; isBusy = false; wake() }
        // 问的时候窗口又排过了：他答应的不是现在这一条。
        if let gone, book[window] != gone { throw .cancelled }
        var request = job(action, for: window, settings: settings(), drop: drop, movesHome: gone != nil)
        request.animates = request.settings.smoothMovement && environment.allowsMotion()
        request.continuesMove = interrupted == window
        let job = request
        // 写到一半被取消也要读回并留下还原点，所以不取消这个任务，只叫它别再写。
        let stop = StopFlag(), owner = owner, system = environment.windows
        // 可能换屏的不让打断：停在半路时，下一个动作会认错屏。
        if job.animates, drop == nil, action != .restore, action.displayStep == nil { moving = (window, action, stop) }
        let task = Task { [weak self] () -> Result<LayoutReport, ActionError> in
            do throws(ActionError) {
                return .success(try await owner.run(tr("排窗"), work: {
                    try await job.carryOut(on: system) { stop.isSet(canResize: $0) }
                }, commit: { self?.keep($0, of: window); return $0 }))
            } catch { return .failure(error) }
        }
        running = task
        let result = await withTaskCancellationHandler { await task.value } onCancel: { stop.set() }
        if Task.isCancelled { throw .cancelled }
        let report = try result.get()
        if report.isStopped { throw .cancelled }
        return report
    }
    private func job(_ action: LayoutAction, for window: ScreenTarget.Window, settings: LayoutSettings, drop: PendingDrop? = nil, movesHome: Bool = false) -> Job {
        Job(action: action, window: window, settings: settings, displays: environment.displays.layout(), pointer: environment.displays.pointer,
            drop: drop, record: book[window], movesHome: movesHome, cycle: cycle, known: book.windows)
    }
    /// 现在对停在 `current` 的窗口执行，会放到哪里；说不准的为 nil。与执行用同一份算法，只算，不读写窗口。
    func landing(of action: LayoutAction, for window: ScreenTarget.Window, at current: CGRect, canResize: Bool, settings: LayoutSettings) -> CGRect? {
        let job = job(action, for: window, settings: settings)
        return action == .restore ? job.back(from: current, canResize: canResize)?.target : job.destination(from: current, canResize: canResize)?.target
    }
    /// 有没有可还原的。原来的屏断开了也算有：执行时会问。
    func canRestore(_ window: ScreenTarget.Window, at current: CGRect) -> Bool {
        guard let record = book[window] else { return false }
        let job = job(.restore, for: window, settings: LayoutSettings())
        return job.settled(at: current) != nil || job.home(of: record, canResize: true) == nil
    }
    private func keep(_ report: LayoutReport, of window: ScreenTarget.Window) {
        if report.isStopped { if case .set = report.record { interrupted = window } } else if interrupted == window { interrupted = nil }
        book.keep(only: report.alive)
        book.apply(report.record, to: window)
        cycle = report.isStopped ? nil : report.cycle
    }
    /// 等正在跑的那一个结束，清掉全部记录。不动任何窗口。
    func finish() async {
        _ = await running?.value
        running = nil; cycle = nil; interrupted = nil; book = RestoreBook()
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
        private let state = Mutex((all: false, resizable: false))
        func isSet(canResize: Bool) -> Bool { state.withLock { $0.all || canResize && $0.resizable } }
        func set() { state.withLock { $0.all = true } }
        /// 要改大小的动作在大小固定的窗口上做不成，不能为它把窗口停在半路。
        func redirect(to action: LayoutAction) { state.withLock { if action.needsResizing { $0.resizable = true } else { $0.all = true } } }
    }
}

/// 一次布局要用的全部输入，在主线程备好；之后只在后台读写窗口。
private struct Job: Sendable {
    let action: LayoutAction, window: ScreenTarget.Window
    let settings: LayoutSettings, displays: DisplayLayout, pointer: CGPoint
    let drop: PendingDrop?, record: RestoreBook.Record?, movesHome: Bool, cycle: SizeCycle?, known: Set<ScreenTarget.Window>

    var animates = false, continuesMove = false

    /// - Parameter isStopped: 给它这扇窗能不能改大小，返回该不该停。
    func carryOut(on system: any WindowSystem, isStopped: @Sendable (Bool) -> Bool) async throws(ActionError) -> LayoutReport {
        // 排队期间窗口可能关了。编号会被复用，所以连进程一起核对，绝不改动别的窗口（WIN-03）。
        guard let listed = system.info(window) else { throw .stale }
        var report = LayoutReport(ending: .noWindow, frame: listed.frame)
        if !known.isEmpty { report.alive = system.existing(known) }
        do throws(WindowFault) {
            let traits = try await system.inspect(window, timeout: 1), canResize = traits.canResize
            @Sendable func stop() -> Bool { isStopped(canResize) }
            report.frame = traits.frame
            switch Targeting.inspect(traits, displays: displays) {
            case .notAWindow: return report
            case .immovable: report.ending = .immovable; return report
            case .untrusted: throw .untrusted
            case .sizeFixed where action.needsResizing: report.ending = .sizeFixed; return report
            case .sizeFixed, .movable: break
            }
            if action == .restore { try await restore(&report, canResize: canResize, on: system, stop: stop) } else { try await arrange(&report, canResize: canResize, on: system, stop: stop) }
            report.isStopped = stop()
        } catch {
            if error == .untrusted { throw .needsPermission(.accessibility) }
            report.ending = .immovable
        }
        return report
    }

    /// 还原以外的动作该放到哪里、在哪块屏、连按到第几步。
    func destination(from current: CGRect, canResize: Bool) -> (target: CGRect, display: Display, step: Int)? {
        // 松手之后那块屏断开了就不放，不拿旧坐标把窗口送到屏幕外。
        guard let here = drop.map({ drop in displays.displays.first { $0.uuid == drop.display.uuid } }) ?? displays.current(for: current, pointer: pointer) else { return nil }
        var display = here
        if let step = action.displayStep {
            guard let next = displays.neighbor(of: here, step: step) else { return nil }   // 受理之后屏幕断开了
            display = next
        }
        let step = canResize && settings.cycleSizes && drop == nil ? SizeCycle.step(after: cycle, action, window: window, displayUUID: display.uuid, current: current) : 0
        let target = display == here ? Geometry.target(for: action, current: current, on: display, settings: settings, step: step, canResize: canResize)
            : Geometry.crossed(current, from: here, to: display, settings: settings, canResize: canResize)
        return target.map { ($0, display, step) }
    }
    /// 「还原」此刻照哪一条做；没有可还原的为 nil。
    func settled(at current: CGRect) -> RestoreBook.Record? {
        displays.current(for: current, pointer: pointer).flatMap { record?.settled(at: current, on: $0, in: displays) }
    }
    /// 照这条记录该回到哪里；那块屏断开了为 nil。断开又接回来、换了位置或分辨率的按现在的样子换算，原来的坐标可能已经在屏幕外。
    func home(of record: RestoreBook.Record, canResize: Bool) -> (display: Display, target: CGRect)? {
        displays.displays.first { $0.uuid == record.home.uuid }.map {
            ($0, $0.frame == record.home.frame ? record.before : Geometry.carried(record.before, from: record.home, to: $0, canResize: canResize))
        }
    }
    func back(from current: CGRect, canResize: Bool) -> (display: Display, target: CGRect)? { settled(at: current).flatMap { home(of: $0, canResize: canResize) } }

    private func arrange(_ report: inout LayoutReport, canResize: Bool, on system: any WindowSystem, stop: @Sendable () -> Bool) async throws(WindowFault) {
        let current = report.frame
        // 中间帧不能成为还原点。用户在两次指令间自己移动过窗口时，仍以实际位置为准。
        let before = drop?.before ?? (continuesMove ? settled(at: current)?.before : nil) ?? current
        report.ending = .unchanged
        guard let (target, display, step) = destination(from: current, canResize: canResize) else { return }
        if !target.isClose(to: current) {
            let resize = canResize && !target.size.isClose(to: current.size)
            let (landed, frame, isSure) = try await placeInReach(target, from: current, resize: resize, on: display, system, stop: stop)
            report.frame = frame
            let hasChanged = !report.frame.isClose(to: current)
            if !isSure || hasChanged && !report.frame.isClose(to: before), let home = displays.current(for: before, pointer: pointer),
               let old = displays.current(for: current, pointer: pointer), let new = displays.current(for: report.frame, pointer: pointer) {
                report.record = .set(isSure ? .init(home: home, before: before, after: report.frame, place: new)
                    : .init(home: home, before: before, after: current, place: old, unanswered: record?.settled(at: current, on: old, in: displays).map { [$0] } ?? []))
            }
            // 位置已经在那里、或写进去过又被补位挪回来，都是只差大小；一点没动才是不让动。
            let onlySizeRefused = isSure && (!landed.isClose(to: current) || current.origin.isClose(to: target.origin))
            report.ending = report.frame.isClose(to: target) || hasChanged || onlySizeRefused ? .done : .immovable
            if !isSure { return }   // 不知道最后停在哪里，连按从头来
        }
        // 吸附不算连按的第一下，也断开之前的。
        if canResize, action.isHalf, settings.cycleSizes, drop == nil { report.cycle = SizeCycle(window: window, action: action, displayUUID: display.uuid, frame: report.frame, step: step) }
    }

    private func restore(_ report: inout LayoutReport, canResize: Bool, on system: any WindowSystem, stop: @Sendable () -> Bool) async throws(WindowFault) {
        report.ending = .nothingToRestore
        let current = report.frame
        guard let stored = record, let here = displays.current(for: current, pointer: pointer) else { return }
        let settled = settled(at: current), source = settled ?? stored
        var record = source, home = source.home, target = source.before
        if movesHome {
            // 从此以这块屏为准，只还原了一部分时重试不必再问。
            home = here; target = Geometry.carried(source.before, from: source.home, to: here, canResize: canResize)
            record = .init(home: here, before: target, after: current, place: here)
        } else {
            guard let back = self.home(of: source, canResize: canResize) else { report.ending = .displayGone; return }
            guard settled != nil else {
                // 用户自己挪过：不把他摆好的位置冲掉。还停在写之前的位置时留着，对方可能稍后才照做。
                if !stored.isUntouched(at: current, in: displays) { report.record = .drop }
                return
            }
            (home, target) = back
        }
        let (_, frame, isSure) = try await placeInReach(target, from: current, resize: canResize, on: home, system, stop: stop)
        report.frame = frame
        if frame.isClose(to: target) { report.record = .drop; report.ending = .done; return }
        let positionIsBack = frame.origin.isClose(to: target.origin)
        report.ending = !isSure || positionIsBack || !frame.isClose(to: current) ? .partlyRestored(positionIsBack: positionIsBack) : .immovable
        if movesHome, report.ending == .immovable { return }   // 一点没动，原来那条照旧留着
        // 没全还原就留着，可以重试；记下现在的位置，免得下次被当成用户挪过。
        if isSure { record.after = frame; record.place = displays.current(for: frame, pointer: pointer) ?? here } else { record = .init(home: record.home, before: record.before, after: current, place: here, unanswered: [record]) }
        report.record = .set(record)
    }

    /// 写入，之后保证标题栏够得着：应用撑大了自己、或只照做了一部分时，标题栏可能到了屏幕外。只补一次位置，不反复强改（WIN-13）。
    /// - Returns: `landed` 是第一次写完的位置，`frame` 是最后的。
    private func placeInReach(_ target: CGRect, from current: CGRect, resize: Bool, on display: Display, _ system: any WindowSystem,
                              stop: @Sendable () -> Bool) async throws(WindowFault) -> (landed: CGRect, frame: CGRect, isSure: Bool) {
        let motion = animates ? WindowMotion(start: current, displayID: display.id) : nil
        let (landed, isSure) = try await place(target, from: current, resize: resize, on: system, motion: motion, stop: stop)
        guard isSure, !landed.isClose(to: target), !stop() else { return (landed, landed, isSure) }
        // 到了要去的屏就只看那块：撑大的部分探进隔壁再多，也不能把它送过去。没肯挪的看它原来那块；哪块都不沾才拉回要去的那块。
        let hasStayed = landed.origin.isClose(to: current.origin)
        let actual = !hasStayed && display.frame.intersects(landed) ? display
            : displays.current(for: hasStayed ? current : landed, pointer: pointer).flatMap { $0.frame.intersects(landed) ? $0 : nil } ?? display
        guard Geometry.isOutOfReach(landed, in: actual.visible),
              let moved = try? await place(Geometry.shifted(landed, into: actual.visible), from: landed, resize: false, on: system, stop: stop) else { return (landed, landed, isSure) }
        return (landed, moved.frame, moved.isSure)
    }

    /// 写入并得到窗口此刻的位置。读不回来时改问窗口列表，它不用等对方；`isSure` 为假是说对方可能稍后才照做，现在的位置不算数。
    private func place(_ rect: CGRect, from current: CGRect, resize: Bool, on system: any WindowSystem, motion: WindowMotion? = nil, stop: @Sendable () -> Bool) async throws(WindowFault) -> (frame: CGRect, isSure: Bool) {
        do throws(WindowFault) { return (try await system.place(window, rect, motion: motion, resize: resize, stop: stop), true) } catch {
            guard error == .unconfirmed else { throw error }
            let frame = system.info(window)?.frame ?? current
            return (frame, frame.isClose(to: rect))
        }
    }
}
