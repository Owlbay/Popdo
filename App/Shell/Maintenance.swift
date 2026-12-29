import Contracts
import Foundation
import PluginRuntime

/// 组件关着、但留有数据时的维护，如清理到期的剪贴板历史（HIS-08、8.4 节）。
/// 启动完成、系统唤醒、日期变更时各做一次，不设定时器，也不创建组件实例（MOD-01）。自动检查更新借同样三个时机。
@MainActor final class Maintenance {
    typealias Work = @MainActor (SettingsContext) async -> Void
    private let works: [ComponentID: Work], runtime: PluginRuntime, data: DataVault, patience: Duration
    private let context: @MainActor (ComponentID) -> SettingsContext?, checkUpdates: (@MainActor () -> Void)?
    private var running: [ComponentID: Task<Void, Never>] = [:]
    /// 没有正在做的。只看不动；要让它停下用 `settle(_:)`。
    var isIdle: Bool { running.isEmpty }
    private var holds: [UUID: Set<ComponentID>] = [:]
    private var subscriptions: [Subscription] = []

    /// - Parameters:
    ///   - patience: `settle(_:)` 最多等这么久。
    ///   - checkUpdates: 到了时机就调用，该不该查由它自己判断。
    ///   - context: 给组件造一个设置上下文，用完由这里 `close()`；返回 nil 则这次不维护。
    init(_ works: [ComponentID: Work], runtime: PluginRuntime, data: DataVault, patience: Duration = .seconds(5), checkUpdates: (@MainActor () -> Void)? = nil,
         context: @escaping @MainActor (ComponentID) -> SettingsContext?) {
        self.works = works; self.runtime = runtime; self.data = data; self.patience = patience; self.checkUpdates = checkUpdates; self.context = context
    }

    /// 启动完成时调用一次：先做一遍，再等唤醒与日期变更。恢复模式下全部功能都不运行，维护也不做（PLG-05），也不自动检查更新。
    func start(events: any SystemEvents, notifications: NotificationCenter = .default) {
        guard !works.isEmpty || checkUpdates != nil, !runtime.recovering, subscriptions.isEmpty else { return }
        let token = notifications.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.run() }
        }
        nonisolated(unsafe) let observer = token
        subscriptions = [events.observe { [weak self] in if $0 == .didWake { self?.run() } },
                         Subscription { notifications.removeObserver(observer) }]
        run()
    }

    /// 维护只管关着的：开着时由实例自己清；开着却没有实例的，等它下次恢复。
    private func run() {
        checkUpdates?()
        for (id, work) in works where running[id] == nil && runtime.state(of: id) == .off && !holds.values.contains(where: { $0.contains(id) }) {
            guard DataClass.allCases.contains(where: { data.existingDirectory(for: id, kind: $0) != nil }), let context = context(id) else { continue }
            running[id] = Task { [weak self] in
                if !Task.isCancelled { await work(context) }
                context.close()
                self?.running[id] = nil
            }
        }
    }

    /// 开启、清数据之前调用：取消这些组件正在进行的维护并等它退出。
    /// 返回假即超时，维护可能还在动数据，这一次不要往下做。
    func settle(_ ids: Set<ComponentID>) async -> Bool {
        let tasks = ids.compactMap { running[$0] }
        if tasks.isEmpty { return true }
        tasks.forEach { $0.cancel() }
        // 不用任务组：它要等全部子任务结束，不响应取消的维护会把这里一直拖住。
        let (stream, out) = AsyncStream<Bool>.makeStream()
        Task { for task in tasks { await task.value }; out.yield(true) }
        let timer = Task { [patience] in try? await Task.sleep(for: patience); out.yield(false) }
        defer { timer.cancel() }
        for await isDone in stream { return isDone }
        return false
    }
    /// 凭据在手期间不对这些组件开始新的维护。`settle` 返回之后到真正开启、删完之间还要等用户答话，
    /// 这时系统唤醒会再起一轮，所以先领它，再 `settle`。
    func hold(_ ids: Set<ComponentID>) -> Subscription {
        let key = UUID()
        holds[key] = ids
        return Subscription { [weak self] in self?.holds[key] = nil }
    }
}
