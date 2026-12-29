import Contracts
import Foundation

/// 定时看剪贴板有没有变，把一次变化连同这段时间当过前台的应用交出去。
/// 没变时只读一个整数：不读类型，不碰磁盘（9.3 节）。
@MainActor final class Sampler {
    static let interval = 0.5, tolerance = 0.1
    /// 读到时还没写完的，之后至多再看几次。清空后一直空着是常事，不能没完没了。
    nonisolated static let relooks = 3

    private let environment: HistoryEnvironment, generation: Generation
    /// 取词借用剪贴板的起止。没领到是 nil，照常采样。
    private let borrow: (any ClipboardBorrow)?
    /// 每次检查顺带叫一次，比一次到期时刻。
    private let onTick: () -> Void
    /// 处理一次变化。同一时间只有一次在进行。
    private let take: (Change) async -> Outcome
    /// 代次在看到变化的当时取：等 Task 轮到时，用户可能已经按了暂停。
    struct Change {
        var count: Int, sources: Set<String>, generation: Int, relooks = Sampler.relooks
        /// 有就是已经记下，这一次只看有没有补上要跳过的标记。
        var recorded: Recorded?
    }
    struct Recorded: Equatable { var id: Int64, at: Date }
    enum Outcome: Equatable { case settled, unfinished, recorded(Recorded) }

    private var timer: Subscription?, front: Subscription?, borrowed: Subscription?
    private var baseline = 0
    /// 上次检查以来当过前台的应用。
    private var seen: Set<String> = []
    private(set) var working: Task<Void, Never>?
    /// 进行中又来的变化，只记最新的那个。
    private var pending: Change?
    /// 还没写完的，或刚记下、要防标记晚到的那次，下一次检查再看。
    private var waiting: Change?
    private var isHeld = false

    init(_ environment: HistoryEnvironment, _ generation: Generation, _ borrow: (any ClipboardBorrow)?, onTick: @escaping () -> Void, take: @escaping (Change) async -> Outcome) {
        self.environment = environment; self.generation = generation; self.borrow = borrow; self.onTick = onTick; self.take = take
    }
    var isRunning: Bool { timer != nil }

    /// 从现在的计数起：之前的内容不补录（HIS-01）。
    func start() {
        guard !isRunning else { return }
        baseline = environment.feed.changeCount
        seen = Set([environment.frontApps.current].compactMap(\.self))
        front = environment.frontApps.observe { [weak self] app in
            guard let self else { return }
            check(now: app)
        }
        // 还原后的计数当作看过了，借用那一段就不会记下；没还原的是别人刚写的，照常看。
        borrowed = borrow?.observe { [weak self] restored in
            if let restored { self?.baseline = restored }
        }
        timer = environment.every(Self.interval, Self.tolerance) { [weak self] in
            guard let self else { return }
            onTick()
            check(now: environment.frontApps.current, isTimed: true)
        }
    }
    func stop() { timer = nil; front = nil; borrowed = nil; pending = nil; waiting = nil; seen = [] }
    /// 等在途的那次做完。
    func finish() async { stop(); await working?.value }

    /// 自己写剪贴板期间停住；写完从写入后的计数接着看，所以不会把自己写的又记一遍（HIS-04）。
    func pauseWhileWriting(_ write: () async -> Int?) async -> Int? {
        isHeld = true
        let count = await write()
        if let count { baseline = count }
        isHeld = false
        return count
    }

    /// - Parameter app: 现在的前台应用。它和上次检查以来的都算进这一次，之后只剩它。
    /// - Parameter isTimed: 定时来的。复制后切走应用往往紧跟着来一次检查，那时标记多半还没补上，刚记下的只等定时的这次。
    private func check(now app: String?, isTimed: Bool = false) {
        guard isRunning else { return }
        if let app { seen.insert(app) }
        guard !isHeld, borrow?.isBorrowed != true else { return }
        let count = environment.feed.changeCount, sources = seen
        seen = Set([app].compactMap(\.self))
        let change: Change
        if count != baseline { change = Change(count: count, sources: sources, generation: generation.current) }
        else if let last = waiting, last.count == count, isTimed || last.recorded == nil {
            change = Change(count: count, sources: last.sources.union(sources), generation: last.generation, relooks: last.relooks - 1, recorded: last.recorded)
        } else { return }
        baseline = count; waiting = nil
        if working == nil { work(change) } else { pending = change }
    }
    private func work(_ change: Change) {
        working = Task { [weak self] in
            let outcome = await self?.take(change)
            guard let self else { return }
            working = nil
            if isRunning {
                switch outcome {
                case .unfinished where change.relooks > 0: waiting = change
                case .recorded(let recorded): waiting = change; waiting?.recorded = recorded
                default: break
                }
            }
            if let next = pending { pending = nil; work(next) }
        }
    }
}
