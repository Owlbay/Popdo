import CapabilityAccess
import Contracts
import Words

extension PluginManifest {
    /// 有自己开关的组件，不含公共部分。
    var switchable: [ComponentManifest] { components.filter { !$0.isShared } }
}

/// 开关的持久化形状。只记用户意图，运行状态不落盘。公共部分没有开关，不在里面。
public struct SwitchBook: Codable, Sendable, Equatable {
    public private(set) var enabled: Set<ComponentID> = []
    /// 用总开关关闭时记下的选择；没有记录即「首次打开」（PLG-06）。
    public private(set) var remembered: [PluginID: Set<ComponentID>] = [:]
    /// 已经处理过默认值的组件。升级后只对新出现的组件套用默认，用户关过的保持关闭（2.5 节）。
    public private(set) var known: Set<ComponentID> = []
    public init() {}

    /// 启动时调用：首次见到的组件按默认值处理；所属插件已被用户整个关掉的，保持关闭。
    public mutating func adopt(_ catalog: Catalog) {
        // 由普通组件改成公共部分的，把旧记录去掉。
        let shared = catalog.components.filter(\.isShared).map(\.id)
        enabled.subtract(shared); known.subtract(shared)
        for plugin in catalog.plugins {
            let ids = Set(plugin.switchable.map(\.id)), old = ids.intersection(known)
            let wasClosed = !old.isEmpty && enabled.isDisjoint(with: old)
            for component in plugin.switchable where !known.contains(component.id) {
                known.insert(component.id)
                if component.enabledByDefault, !wasClosed { enabled.insert(component.id) }
            }
        }
    }
    /// 打开整个插件要启用哪些；空集表示多个组件且默认都关，须由用户先勾选。
    public func selection(opening plugin: PluginManifest) -> Set<ComponentID> {
        let all = Set(plugin.switchable.map(\.id))
        let last = remembered[plugin.id]?.intersection(all) ?? []
        if !last.isEmpty { return last }
        let defaults = Set(plugin.switchable.filter(\.enabledByDefault).map(\.id))
        return defaults.isEmpty && all.count == 1 ? all : defaults
    }
    mutating func turnOn(_ ids: Set<ComponentID>, in plugin: PluginID) {
        enabled.formUnion(ids); known.formUnion(ids); remembered[plugin] = nil
    }
    /// 逐个关掉最后一个组件时不留记录，下次打开自然按首次处理。
    mutating func turnOff(_ ids: Set<ComponentID>, remembering plugin: PluginID?) {
        if let plugin { remembered[plugin] = ids }
        enabled.subtract(ids)
    }
}

public enum ComponentState: Sendable, Equatable {
    case off
    /// 已启用，尚无实例。
    case idle
    case live
    case stopping
    /// 未放干净，保留旧实例供重试，期间禁止创建新实例（MOD-03）。
    case releaseFailed(String)
}

public enum UnsavedDecision: Sendable { case save, discard }

/// 组件生命周期的唯一写入者。
@MainActor public final class PluginRuntime: ComponentHost {
    private struct Running { let instance: any Component; let owner: Owner }

    public let catalog: Catalog
    public let changes = ChangeSignal()
    public private(set) var switches: SwitchBook
    /// 恢复启动（按住 Shift）：只有宿主动作可用。
    public let recovering: Bool

    /// 三个接点由 App/Composition 接上。
    public var persist: (SwitchBook) -> Void = { _ in }
    /// 接到 `CommandRouter.drain`。逐个组件调用，互不等待。
    public var drain: (ComponentID) async -> Void = { _ in }
    /// 一次给出全部未保存项，界面先告知总数，再给「全部保存、全部放弃、逐项处理、取消」（PIN-04）。
    /// 返回 nil 即取消；漏答任何一项也按取消处理。由插件中心界面实现；测试给固定答案。
    public var askUnsaved: ([(component: ComponentID, item: UnsavedItem)]) async -> [ContentVersion: UnsavedDecision]? = { _ in nil }

    private let ledger: Ledger
    private let capabilities: CapabilityRegistry
    private let grace: Duration
    private let types: [ComponentID: any Component.Type]
    private var running: [ComponentID: Running] = [:]
    private var transitions: [ComponentID: ComponentState] = [:]
    private var epochs: [ComponentID: Int] = [:]
    /// 停用流程进行中的组件。询问阶段组件仍可正常使用，但不接受第二次停用。
    private var closing: Set<ComponentID> = []
    /// 已经发出、还没返回的 `shutdown()`。重试前先等它，同一实例不会有两次收尾并发。
    private var shutdowns: [ComponentID: Task<Result<Void, ActionError>, Never>] = [:]
    /// 退出：询问阶段仍可反悔、应用照常可用；提交后不再接受任何业务调用。
    private enum Quit { case no, asking, committed }
    private var quit = Quit.no

    /// - Parameter types: 全部组件类型，含宿主组件；冲突双方都可以在里面，被隔离的不会创建。
    /// - Parameter grace: 等在途调用响应取消、等 `shutdown()` 返回，各自的上限；超过即报告释放失败。
    public init(catalog: Catalog, types: [any Component.Type], capabilities: CapabilityRegistry, ledger: Ledger,
                switches: SwitchBook, recovering: Bool = false, grace: Duration = .seconds(3)) {
        self.catalog = catalog; self.capabilities = capabilities; self.ledger = ledger
        self.recovering = recovering; self.grace = grace
        self.types = Dictionary(types.map { ($0.manifest.id, $0) }, uniquingKeysWith: { first, _ in first })
        var book = switches
        book.adopt(catalog)
        self.switches = book
    }

    public func state(of id: ComponentID) -> ComponentState {
        transitions[id] ?? (running[id] != nil ? .live : id == .host || isOn(id) ? .idle : .off)
    }
    /// 开关开着，不论实例在不在、停没停干净。公共部分没有自己的开关：同插件任一普通组件开着就算开着。
    public func isOn(_ id: ComponentID) -> Bool {
        guard catalog.component(id)?.isShared == true else { return switches.enabled.contains(id) }
        return !siblings(of: id).isDisjoint(with: switches.enabled)
    }
    /// 公共部分所在插件的全部普通组件。
    private func siblings(of shared: ComponentID) -> Set<ComponentID> {
        Set(catalog.plugin(of: shared).flatMap(catalog.plugin)?.switchable.map(\.id) ?? [])
    }

    // MARK: ComponentHost

    public func admission(of id: ComponentID) -> ActionError? {
        if id == .host { return nil }
        guard !recovering, quit != .committed, catalog.component(id) != nil, types[id] != nil else { return .disabled(id) }
        switch state(of: id) {
        case .idle, .live: return nil
        case .off, .stopping, .releaseFailed: return .disabled(id)
        }
    }
    public func liveInstance(of id: ComponentID) -> (any Component)? { running[id]?.instance }
    public func type(of id: ComponentID) -> (any Component.Type)? { catalog.component(id) == nil ? nil : types[id] }

    public func activate(_ id: ComponentID) throws(ActionError) -> (any Component, Owner) {
        if let reason = admission(of: id) { throw reason }
        if let live = running[id] { return (live.instance, live.owner) }
        guard let type = types[id], let manifest = catalog.component(id) else { throw .disabled(id) }
        epochs[id, default: 0] += 1
        let owner = Owner(component: id, epoch: epochs[id]!, ledger: ledger)
        do throws(ActionError) {
            let instance = try type.init(context: capabilities.context(for: owner, manifest: manifest))
            running[id] = Running(instance: instance, owner: owner)
            changes.send()
            return (instance, owner)
        } catch { owner.revoke(); throw error }
    }

    // MARK: 开

    /// 单独打开组件。所属插件原本整个关着时，只打开这一个，之前记住的选择作废。公共部分没有开关，传进来也不理会。
    public func enable(_ requested: Set<ComponentID>) throws(ActionError) {
        let ids = requested.filter { catalog.component($0)?.isShared != true }
        try checkReleased(ids)
        for id in ids { if let plugin = catalog.plugin(of: id) { switches.turnOn([id], in: plugin) } }
        commit()
    }
    /// 打开整个插件。返回 false 表示要先让用户勾选，再调用 `enable(_:)`。
    public func enable(plugin id: PluginID) throws(ActionError) -> Bool {
        guard let plugin = catalog.plugin(id) else { return false }
        let chosen = switches.selection(opening: plugin)
        guard !chosen.isEmpty else { return false }
        try checkReleased(chosen)
        switches.turnOn(chosen, in: id)
        commit()
        return true
    }
    /// 旧实例没放干净就不许重开。同插件的公共部分会随它一起可用，所以也要放干净。
    private func checkReleased(_ ids: Set<ComponentID>) throws(ActionError) {
        let shared = catalog.components.filter { $0.isShared && !siblings(of: $0.id).isDisjoint(with: ids) }.map(\.id)
        for id in ids.union(shared).sorted() where transitions[id] != nil { throw .busy(id, nil) }
    }

    // MARK: 关

    public func disable(plugin id: PluginID) async throws(ActionError) {
        guard let plugin = catalog.plugin(id) else { return }
        try await disable(Set(plugin.components.map(\.id)), remembering: id)
    }
    /// 正常返回 = 已停用；`.cancelled` = 用户取消，全部保持原状；`.busy` = 正在停用或退出；
    /// `.failed(.release, …)` = 已停用但没放干净，可调用 `release` 重试；其他 = 保存失败，全部保持原状。
    public func disable(_ ids: Set<ComponentID>) async throws(ActionError) { try await disable(ids, remembering: nil) }

    private func disable(_ ids: Set<ComponentID>, remembering plugin: PluginID?) async throws(ActionError) {
        guard quit == .no else { throw .busy(nil, nil) }
        let on = ids.intersection(switches.enabled)
        // 还有普通组件开着，公共部分就关不掉，不能报成功。要停它用 `stop(_:)`。
        let kept = ids.filter { catalog.component($0)?.isShared == true && isOn($0) }.subtracting(orphans(after: on))
        guard kept.isEmpty else { throw .notAccepted }
        if !on.isEmpty {
            // 公共部分随最后一个开着的普通组件一起停。询问期间用户可能又开了一个，所以每轮按当时的开关重算。
            try await close({ on.union(self.orphans(after: on)) }) { switches.turnOff(on, remembering: plugin) }
        }
        // 开关早已关掉、但旧实例还没放干净的，不能报成功：清数据的流程以正常返回为准。
        for id in ids.sorted() {
            switch transitions[id] {
            case .stopping: throw .busy(id, nil)
            case .releaseFailed(let text): throw .failed(.release, text)
            default: continue
            }
        }
    }
    /// 关掉这一批之后，再没有普通组件开着的公共部分。
    private func orphans(after ids: Set<ComponentID>) -> [ComponentID] {
        let left = switches.enabled.subtracting(ids)
        return catalog.components.filter { $0.isShared && siblings(of: $0.id).isDisjoint(with: left) && isOn($0.id) }.map(\.id)
    }
    /// 只停实例、不动开关，下一次调用照常重建。清缓存、重置偏好、处理公共部分用；要接着后台工作的，由发起方在停完之后另行恢复。
    /// 同样先问未保存内容，错误的含义与 `disable` 相同。
    public func stop(_ ids: Set<ComponentID>) async throws(ActionError) {
        guard quit == .no else { throw .busy(nil, nil) }
        try await close({ ids }) {}
    }

    /// 占下这一批、问完、提交、收尾。有一个正在停用或重新释放就不做，开关与实例都保持原状。
    /// - Parameter scope: 每轮重新取，范围因此能随询问期间的变化增减。
    private func close(_ scope: () -> Set<ComponentID>, committing change: () -> Void) async throws(ActionError) {
        var mine: Set<ComponentID> = []
        defer { closing.subtract(mine) }
        try await settleUnsaved { () throws(ActionError) in
            let ids = scope()
            if let taken = ids.filter({ transitions[$0] == .stopping || closing.contains($0) && !mine.contains($0) }).min() { throw .busy(taken, nil) }
            closing.subtract(mine); mine = ids; closing.formUnion(ids)
            return ids
        }
        change()
        try await shutDown(mine)
    }
    /// 退出应用：同样先问完、保存、收尾，但不改开关。询问期间新开的组件也会被问到。
    /// 除 `.failed(.release, …)` 外的错误都表示不退出、一切照旧。
    public func prepareToQuit() async throws(ActionError) {
        guard quit == .no, closing.isEmpty, !transitions.values.contains(.stopping) else { throw .busy(closing.min(), nil) }
        quit = .asking
        do throws(ActionError) { try await settleUnsaved { Set(self.running.keys) } } catch { quit = .no; throw error }
        quit = .committed
        try await shutDown(Set(running.keys))
    }

    /// 组件的动作要丢掉自己的内容之前，照停用那样问完、存完，但不停它。错误的含义与 `disable` 相同。
    public func settleUnsaved(of id: ComponentID) async throws(ActionError) {
        guard quit == .no, transitions[id] == nil, !closing.contains(id) else { throw .busy(id, nil) }
        closing.insert(id)
        defer { closing.remove(id) }
        try await settleUnsaved { [id] }
    }

    /// 停用分两段（PLG-03、PLG-06）。
    /// 第一段在这里：只询问和保存，随时可以反悔；「放弃」只记录决定，不立即丢弃。
    /// 正常返回时已确认再无未决内容，调用方必须接着同步提交，中间不得有 `await`。
    /// - Parameter scope: 每轮重新取，退出时因此不会漏掉询问期间新开的组件。抛错即停止，与取消一样保持原状。
    private func settleUnsaved(_ scope: () throws(ActionError) -> Set<ComponentID>) async throws(ActionError) {
        var discarded: Set<ContentVersion> = []
        while true {
            let pending = try scope().sorted().flatMap { id in
                (running[id]?.instance.unsaved ?? []).filter { !discarded.contains($0.id) }.map { (component: id, item: $0) }
            }
            if pending.isEmpty { return }
            guard let answers = await askUnsaved(pending), pending.allSatisfy({ answers[$0.item.id] != nil }) else { throw .cancelled }
            for (id, item) in pending {
                if answers[item.id] == .discard { discarded.insert(item.id); continue }
                // 询问和保存前几项时窗口照常可用，用户可能已经自己存好或关掉了它，不能再存一次（SES-04）。
                guard isUnsaved(item, in: id) else { continue }
                try await item.save()
                // 声称保存成功却仍是未保存：按失败处理，避免反复询问。
                if isUnsaved(item, in: id) { throw .failed(.file, tr("「\(item.title)」没有保存成功")) }
            }
        }
    }
    private func isUnsaved(_ item: UnsavedItem, in id: ComponentID) -> Bool {
        running[id]?.instance.unsaved.contains { $0.id == item.id } == true
    }
    /// 第二段。到 `commit()` 为止是同步的提交点：入口、热键同时撤下，旧结果写不回来。
    /// 之后各组件同时收尾、各自计时，一个卡住不影响别的放干净。
    private func shutDown(_ ids: Set<ComponentID>) async throws(ActionError) {
        let live = ids.sorted().filter { running[$0] != nil }
        for id in live { running[id]!.owner.revoke(); transitions[id] = .stopping }
        commit()
        let jobs = live.map { id in
            Task { () -> ActionError? in do throws(ActionError) { try await finish(id); return nil } catch { return error } }
        }
        var failure: ActionError?
        for job in jobs { if let error = await job.value { failure = failure ?? error } }
        if let failure { throw failure }
    }

    /// 释放失败后的重试，始终作用于原来的实例。
    public func release(_ id: ComponentID) async throws(ActionError) {
        switch transitions[id] {
        case .releaseFailed where quit == .no: break
        case .releaseFailed, .stopping: throw .busy(id, nil)
        default: return
        }
        transitions[id] = .stopping
        changes.send()
        try await finish(id)
    }

    private func finish(_ id: ComponentID) async throws(ActionError) {
        do throws(ActionError) { try await cleanUp(id) } catch {
            let text = if case .failed(_, let text) = error { text } else { tr("资源未能释放") }
            transitions[id] = .releaseFailed(text)
            changes.send()
            throw .failed(.release, text)
        }
        running[id] = nil; transitions[id] = nil
        changes.send()
    }
    private func cleanUp(_ id: ComponentID) async throws(ActionError) {
        let drained = await withinGrace { await self.drain(id) } != nil
        if let earlier = shutdowns[id] {
            guard await withinGrace({ await earlier.value }) != nil else { throw .failed(.release, tr("收尾没有结束")) }
        }
        // 在途调用没结束也照样收尾：先把窗口关掉、图像放掉，再如实报告。
        guard let instance = running[id]?.instance else { return }
        let work = Task { () -> Result<Void, ActionError> in
            do throws(ActionError) { try await instance.shutdown(); return .success(()) } catch { return .failure(error) }
        }
        shutdowns[id] = work
        guard let result = await withinGrace({ await work.value }) else { throw .failed(.release, tr("收尾没有结束")) }
        shutdowns[id] = nil
        try result.get()
        guard drained else { throw .failed(.release, tr("仍有操作没有结束")) }

        ledger.retryCleanup(of: id)
        // 后台线程上放手的最后一份可能还在清理，等它有结果再下结论。
        let deadline = ContinuousClock.now + grace
        while ledger.entries(of: id).contains(where: { $0.stage == .cleaning }), .now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        let left = Set(ledger.entries(of: id).map(\.label)).sorted()
        if !left.isEmpty { throw .failed(.release, tr("仍占用：\(Words.list(left))")) }
    }

    /// 超过宽限返回 nil，`work` 继续在后台跑：不响应取消的代码不能让停用或退出一直卡住。
    private func withinGrace<Value: Sendable>(_ work: @escaping @MainActor () async -> Value) async -> Value? {
        let (stream, out) = AsyncStream<Value?>.makeStream()
        Task { out.yield(await work()) }
        let timer = Task { try? await Task.sleep(for: grace); out.yield(nil) }
        defer { timer.cancel() }
        for await result in stream { return result }
        return nil
    }

    private func commit() { persist(switches); changes.send() }
}
