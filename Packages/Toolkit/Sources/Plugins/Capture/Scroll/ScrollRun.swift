import AppKit
import Contracts
import CoreVideo
import LiveCapture
import Words

/// 为什么停的，用在询问里。用户自己按完成的没有。
struct Ended: Equatable {
    let title: String, detail: String
    init?(_ reason: LiveEnding.Reason, failure: String?, height: Int, horizontal: Bool = false) {
        // 固定的几种原因各写整句。拼接自己出的错只有原因那一段，英文把它放在后面，免得补句号。
        if let failure { title = tr("\(failure)，长截图停了") } else {
            switch reason {
            case .stopped: return nil
            case .locked: title = tr("屏幕已锁定，长截图停了")
            case .sleeping: title = tr("电脑睡眠，长截图停了")
            case .displayRemoved: title = tr("显示器断开，长截图停了")
            case .targetClosed: title = tr("窗口关闭，长截图停了")
            case .permissionRevoked: title = tr("录屏权限被关闭，长截图停了")
            default: title = tr("截图出错，长截图停了")
            }
        }
        detail = horizontal ? tr("已拼的 \(String(height)) 像素宽已保留。") : tr("已拼的 \(String(height)) 像素高已保留。")
    }
}

/// 本模块自己给出的、会让一行都没截到的原因。抛 `error`，询问里写 `sentence`；按整个错误值对上，哪种语言都一样。
enum Missed: CaseIterable {
    case badFormat, unreadable, nothing
    var error: ActionError {
        let text = switch self { case .badFormat: tr("画面格式不对"); case .unreadable: tr("读不到画面"); case .nothing: tr("没有截到画面") }
        return .failed(.capture, text)
    }
    var sentence: String {
        switch self { case .badFormat: tr("画面格式不对。"); case .unreadable: tr("读不到画面。"); case .nothing: tr("没有截到画面。") }
    }
}

/// 一次长截图，从准备条收起到拼好。停稳的帧交给 `ScrollTake`，按答复换提示、更新预览。
@MainActor final class ScrollRun {
    /// 正式的提示条；测试换成不显示的。
    static var makeHints: @MainActor (CGRect?, @escaping (ScrollCommand) -> Void) -> any HintPresenting = { HintPanels(at: $0, run: $1) }

    let call: Invocation, session: any LiveSession, source = ContentSource(), startedAt = Date()
    private let owner: Owner, prompts: any Prompts, workload: any Workload, root: URL, isAgain: Bool
    var horizontal: Bool { call.action == ScrollComponent.horizontal }
    private var breadth: Int { horizontal ? session.geometry.height : session.geometry.width }
    private(set) var take: ScrollTake?
    private(set) var height = 0, seams: [Int] = [], canUndo = false
    private(set) var hint: ScrollHint? { didSet { if hint != oldValue { show() } } }
    /// 起步了，首帧还没到，也没有要求停下。
    private(set) var isStarting = true
    /// 已经有了首帧，算一张长截图了。
    private(set) var isLive = false
    /// 用户要换一个小一点的选区重来。
    private(set) var isShrinking = false
    /// 拼不下去的原因。磁盘满了不算，那可以重试。
    private(set) var failure: (code: FailureCode, text: String)?
    private var isUnwanted = false, isReconfirming = false, isShown = false
    private(set) var side: SidePreview?
    private(set) var hints: (any HintPresenting)?
    private var asking: Task<Void, Never>?, drawing: Task<Void, Never>?, doing: Task<Void, Never>?, watch: Subscription?

    init(_ call: Invocation, _ session: any LiveSession, _ owner: Owner, prompts: any Prompts, workload: any Workload, root: URL, isAgain: Bool) {
        self.call = call; self.session = session; self.owner = owner; self.prompts = prompts; self.workload = workload; self.root = root; self.isAgain = isAgain
    }

    /// 拼到会话结束，交出成图。不要了抛 `.cancelled`；抛错时什么都不留。
    func run() async throws(ActionError) -> (picture: LongPicture, ending: LiveEnding) {
        let feed = FrameFeed(), job: any WorkJob
        do throws(ActionError) { job = try workload.begin(tr("长截图"), .longCapture) } catch { isStarting = false; await session.stop(); throw error }
        defer { job.finish() }
        let take: ScrollTake
        do throws(ActionError) {
            if Task.isCancelled || isUnwanted { throw .cancelled }
            try await session.start(delivering: feed)
            // 首帧这时已经在 `feed` 里，照它的色域定下成图的。
            take = try ScrollTake(format: PageFormat(width: breadth, scale: session.geometry.scale, isWideGamut: feed.isWideGamut, horizontal: horizontal), root: root, owner: owner, workload: workload, job: job)
        } catch {
            isStarting = false
            await session.stop()
            throw isUnwanted ? .cancelled : error
        }
        self.take = take
        isStarting = false; isLive = true; isShown = true
        // 只在这里带一次：每次报尺寸都带，按过「完成」之后迟到的那一次又会把它放出来。首帧刚到就被叫停的不算重来。
        if isAgain, !isUnwanted { call.report(SessionStatus("\(session.geometry.width) × \(session.geometry.height)", isRestart: true)) }
        let side = SidePreview { [weak self] in self?.obey($0) }
        side.picture.horizontal = horizontal
        self.side = side
        hints = Self.makeHints(session.target.place) { [weak self] in self?.obey($0) }
        hint = calm
        session.setFrame(.corners)
        watch = session.changes.observe { [weak self] in self?.stateChanged() }
        let working = Task { for await _ in feed.signals { await handle(feed) } }
        let ending = await withTaskCancellationHandler { await session.ended() } onCancel: { Task { @MainActor in await self.stop() } }
        feed.close()
        watch = nil; asking?.cancel()   // 已经停了，「放弃这张长截图？」没得选了
        call.report(SessionStatus(tr("正在拼接"), isFinishing: true))
        isShown = false
        hints?.show(nil, canUndo: false)
        // 多半一眨眼就完，等一小会儿还没完才说。
        let waiting = Self.later { [weak self] in self?.hints?.show(.finishing, canUndo: false) }
        defer { waiting.cancel(); hints?.close(); hints = nil }
        if isDropped(ending) { await take.discard(); await working.value; throw .cancelled }
        await working.value; await doing?.value
        do throws(ActionError) {
            let picture = try await take.finish()
            if isDropped(ending) { picture.release(); throw .cancelled }   // 等着存最后一块时停用了
            height = picture.height
            return (picture, ending)
        } catch {
            await take.discard()
            throw failure.map { .failed($0.code, $0.text) } ?? error
        }
    }
    private func isDropped(_ ending: LiveEnding) -> Bool { isUnwanted || Task.isCancelled || !owner.isActive || ending.reason == .ownerDeactivated }

    // MARK: 拼接

    private func handle(_ feed: FrameFeed) async {
        let (frame, isRestless) = feed.take()
        if let frame { await accept { take throws(ActionError) in try await take.accept(frame) } }
        // 到上限、盘满、改了分辨率时说的更要紧。
        else if isRestless, hint?.isPaused != true || hint == .lost || hint == .backward || hint == .leftward { say(.moving) }
    }
    /// 换一句提示。分辨率变了而停着时只能是那一句：只有它带着继续的按钮，被冲掉就再也滚不动了。
    private func say(_ next: ScrollHint?) { hint = session.state == .paused(.framingChanged) ? .reframed : next }
    /// 过一小会儿还没取消才做。醒来与取消可能赶在同一拍，所以再看一眼。
    static func later(_ body: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task { if (try? await Task.sleep(for: .milliseconds(300))) != nil, !Task.isCancelled { body() } }
    }
    private func accept(_ work: (ScrollTake) async throws(ActionError) -> ScrollTake.Outcome) async {
        guard let take else { return }
        let before = hint == .reframed ? calm : hint, waiting = Self.later { [weak self] in self?.say(.busy) }
        let outcome: ScrollTake.Outcome
        do throws(ActionError) { outcome = try await work(take) } catch {
            waiting.cancel()
            say(before)
            // `.stale` 是分辨率刚好变了的那一帧，另有提示；停用、放弃的不必说。
            if case .failed(let code, let text) = error { failure = (code, text); await stop() }
            return
        }
        waiting.cancel()
        await refresh(take)
        switch outcome {
        case .grew, .unchanged: say(calm)
        case .backward: say(horizontal ? .leftward : .backward)
        case .lost: say(.lost)
        case .repeated: say(.repeated)
        case .limit: say(.limit)
        case .busy: break   // 另一次正在接着处理它，由那一次说
        case .stuck(let error): say(.stuck(Self.text(error)))
        }
        show()
    }
    /// 没有问题时说什么：还没拼上就提醒往下滚，之后不打扰。
    private var calm: ScrollHint? { seams.isEmpty ? (horizontal ? .rightward : .begin) : nil }
    private static func text(_ error: ActionError) -> String { switch error { case .failed(.diskFull, _): tr("磁盘已满"); case .failed(_, let text): text; default: tr("临时文件没有写成") } }
    /// 跟上成图的尺寸与接缝，只重画变了的那一段。接上与撤回可能前后脚，排着队画，后到的才不会被先前的盖掉。
    private func refresh(_ take: ScrollTake) async {
        let last = drawing, task = Task { await last?.value; await redraw(take) }
        drawing = task
        await task.value
    }
    private func redraw(_ take: ScrollTake) async {
        let progress = await take.progress, canUndo = await take.canUndo, old = seams
        guard progress.height != height || progress.seams != old else { return }
        let row = progress.seams.first { !old.contains($0) } ?? old.first { !progress.seams.contains($0) } ?? 0
        let image = row < progress.height ? try? await take.thumbnail(row..<progress.height, width: min(Int(SidePreview.Shown.width) * 2, breadth)) : nil
        height = progress.height; seams = progress.seams; self.canUndo = canUndo
        side?.picture.replace(from: row, with: image, rows: height - row)
        if isShown { call.report(SessionStatus(horizontal ? "\(height) × \(breadth)" : "\(breadth) × \(height)")) }
        show()
    }
    private func show() {
        guard isShown else { return }
        hints?.show(isReconfirming ? nil : hint, canUndo: canUndo)
        session.setFrame(hint == .lost ? .dashed : .corners)
        side?.show((breadth, height), viewport: horizontal ? session.geometry.width : session.geometry.height, seams: seams, canUndo: canUndo, isPaused: hint?.isPaused == true)
        // 有了首帧才贴上去，免得先露出一块空的。
        if let side, height > 0, side.window == nil, !isAttached { isAttached = true; session.attach(side, at: .trailing) }
    }
    private var isAttached = false

    // MARK: 控制

    func stop() async {
        if !isLive { isUnwanted = true; isStarting = false }
        await session.stop()
    }
    private func obey(_ command: ScrollCommand) {
        switch command {
        case .finish: Task { await stop() }
        case .cancel: discard(shrinking: false)
        case .shrink: discard(shrinking: true)
        case .retry: after { await self.accept { take throws(ActionError) in try await take.retry() } }
        case .undo: after { await self.undo() }
        case .reconfirm: reconfirm()
        }
    }
    /// 重试与撤回一件件做；完成时要等它们做完，正忙着就交不出成图。
    private func after(_ body: @escaping @MainActor () async -> Void) {
        let last = doing
        doing = Task { await last?.value; await body() }
    }
    private func undo() async {
        guard let take, await take.undo() else { return }
        await refresh(take)
        // 盘满的那一块还没存好。
        if case .stuck = hint {} else { say(calm) }
        await accept { take throws(ActionError) in try await take.resume() }
    }
    /// 只有首帧时没什么可丢的，不问。问的时候照常拼。
    private func discard(shrinking: Bool) {
        guard asking == nil else { return }
        asking = Task {
            var isSure = seams.isEmpty
            if !isSure {
                let answer = await prompts.ask(Question(title: tr("放弃这张长截图？"), detail: horizontal ? tr("已拼 \(String(height)) 像素宽，放弃后无法找回。") : tr("已拼 \(String(height)) 像素高，放弃后无法找回。"),
                                                        buttons: [.init(id: "discard", title: tr("放弃"), role: .destructive), .init(id: "keep", title: tr("继续截"), role: .primary, isEscape: true)]))
                isSure = answer.button == "discard"
            }
            if isSure, !Task.isCancelled { isUnwanted = true; isShrinking = shrinking; await session.stop() }
            asking = nil
        }
    }
    private func stateChanged() {
        switch session.state {
        case .paused(.framingChanged): hint = .reframed
        case .running where hint == .reframed: hint = calm
        default: break
        }
    }
    private func reconfirm() {
        guard !isReconfirming else { return }
        isReconfirming = true
        show()   // 确认条贴在同一处，先让开
        Task {
            guard await session.reconfirm() else { return await stop() }
            isReconfirming = false
            show()
        }
    }

    // MARK: 停用时保存

    private(set) var result: LongResult?
    private var isSettled = false, waiters: [CheckedContinuation<Void, Never>] = []
    /// 有了下文：打开了完成窗，或什么都没有。
    func settle(_ result: LongResult?) {
        guard !isSettled else { return }
        isSettled = true; isLive = false
        self.result = result
        if result == nil { source.close() }
        waiters.forEach { $0.resume() }; waiters = []
    }
    func settled() async { if !isSettled { await withCheckedContinuation { waiters.append($0) } } }
    func save() async throws(ActionError) {
        await stop()
        await settled()
        guard let result else { throw .failed(.capture, tr("没有截到画面")) }
        try await result.saveNow()
    }
}
