import Contracts
import Observation

public enum HotkeyRejection: Error, Sendable, Equatable {
    /// 本进程已注册，或别的程序以独占方式占用。
    case occupied
    /// 保存过的绑定现在不合规了，例如用户后来在系统设置里启用了同一组合。只在恢复时出现。
    case reserved
    case system(Int32)
}

/// 系统注册的薄封装，全应用一份。正式实现 `CarbonHotkeys`，测试用内存替身。
@MainActor public protocol HotkeyRegistrar: AnyObject {
    /// 已启用的系统热键（⌘Space 等）。系统允许注册它们，所以必须自己查。
    var reserved: Set<KeyCombo> { get }
    /// handler 参数 true 为按下、false 为松开，连发已滤除。
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection)
    /// 返回后不再有回调。
    func unregister(_ combo: KeyCombo)
}

public struct HotkeyBinding: Codable, Sendable, Equatable {
    public var combo: KeyCombo
    /// 按住说话。只有 triggers 含 `.hold` 的动作才允许。
    public var hold: Bool
    public init(_ combo: KeyCombo, hold: Bool = false) { self.combo = combo; self.hold = hold }
}

public enum BindingState: Sendable, Equatable {
    case unbound
    case active
    /// 偏好保留、按键已释放：组件停用、缺少能力、组件说现在不接受快捷键，或正在录入新组合、`pauseAll()` 期间（此时原因为 nil）。
    case suspended(ActionError?)
    /// 用户把这个组件的全局键整体暂停了（`setPaused`）。偏好保留、按键已释放，不显示键，也不算冲突。
    case paused
    /// 恢复时不能用。只试一次，等用户处理。
    case conflicted(HotkeyRejection)
}

public enum BindFailure: Error, Sendable, Equatable {
    case usedBy(ActionID)
    case reservedBySystem
    /// 与某个界面内的固定键相同。系统会先把按键交给全局键，那个界面里就按不出来了（CTL-03）。
    case fixedKey(ActionID)
    case rejected(HotkeyRejection)
    /// 没有修饰键的常规文字键，或该动作不接受全局入口、不支持这种触发方式。
    case notAllowed
}

/// 全局键的唯一管理者。绑定（用户偏好）与注册（系统状态）分开保存。
/// 可观察：读过绑定或状态的 SwiftUI 界面会自己更新；其他入口用 `changes`。
@MainActor @Observable public final class HotkeyCenter {
    @ObservationIgnored public let changes = ChangeSignal()
    /// 用户的绑定，按动作 ID 保存；动作失效时保留。
    public private(set) var bindings: [ActionID: HotkeyBinding]
    @ObservationIgnored public var persist: ([ActionID: HotkeyBinding]) -> Void = { _ in }
    @ObservationIgnored public var persistPauses: (Set<ComponentID>) -> Void = { _ in }
    /// 按下时为 `usesTarget` 的动作取前台窗口，填进 `Invocation.target`。
    @ObservationIgnored public var target: () -> ScreenTarget? = { nil }
    /// 正在录入新组合：撤下全部全局键，否则系统会先吃掉按键并触发业务。
    /// 录到按键后直接调用 `bind` 即可，它会先结束录入；没过检查时录入继续。
    public var isRecording = false { didSet { if oldValue != isRecording { refresh() } } }
    /// `pauseAll()` 还没结束的占用数。
    @ObservationIgnored private var holds = 0
    @ObservationIgnored private weak var selectionEscape: Subscription?
    /// 全局键被用户整体暂停的组件。
    private var paused: Set<ComponentID>

    @ObservationIgnored private let center: any CommandCenter
    @ObservationIgnored private let registrar: any HotkeyRegistrar
    @ObservationIgnored private let events: (any SystemEvents)?
    private var registered: [ActionID: HotkeyBinding] = [:]
    private var failures: [ActionID: HotkeyRejection] = [:]
    /// 按着的键。只在有键按着时才听锁屏与休眠，空闲时零监听。
    @ObservationIgnored private var held: [ActionID: InvocationID] = [:] { didSet { if oldValue.isEmpty != held.isEmpty { watchEvents() } } }
    @ObservationIgnored private var heldSubscription: Subscription?
    @ObservationIgnored private var subscription: Subscription?

    /// 只记下绑定，不注册；装配完成后调用 `start()`。
    /// - Parameters:
    ///   - bindings: 已保存的绑定；全新安装为空，因此跳过绑定后零注册。
    ///   - paused: 已保存的、整体暂停全局键的组件。
    ///   - events: 按住期间据此在锁屏、休眠时结束会话。
    public init(center: any CommandCenter, registrar: any HotkeyRegistrar, bindings: [ActionID: HotkeyBinding],
                paused: Set<ComponentID> = [], events: (any SystemEvents)? = nil) {
        self.center = center; self.registrar = registrar; self.events = events; self.paused = paused
        var migrated = bindings
        for action in center.catalog.actions {
            for old in action.formerIDs where migrated[action.id] == nil { migrated[action.id] = migrated.removeValue(forKey: old) }
        }
        self.bindings = migrated
    }
    /// 全部能力登记完之后调用一次。登记之前动作都算「缺少能力」，过早对齐会让已保存的热键一个也注册不上。
    public func start() {
        subscription = center.changes.observe { [weak self] in self?.refresh() }
        refresh()
    }

    // MARK: 查询

    public func state(of id: ActionID) -> BindingState {
        guard bindings[id] != nil else { return .unbound }
        if registered[id] != nil { return .active }
        // 组件关着比暂停更要紧：恢复了暂停，键也还用不了。
        if let reason = outage(of: id) { return .suspended(reason) }
        if isOwnerPaused(id) { return .paused }
        return failures[id].map(BindingState.conflicted) ?? .suspended(nil)
    }
    /// 现在按下就有用的组合，供菜单、搜索等处显示；没绑定、停用、所属组件被暂停或有冲突时为 nil。录入与 `pauseAll()` 期间只是暂时撤下，照常显示。
    public func shortcut(for id: ActionID) -> KeyCombo? {
        switch state(of: id) {
        case .active, .suspended(nil): bindings[id]?.combo
        default: nil
        }
    }
    /// 可以改绑的动作。
    public func isBindable(_ action: ActionDescriptor) -> Bool { action.scope == .global && action.entries.contains(.hotkey) }
    /// 描述里的建议键；没有建议即 nil。「恢复默认」就是回到它。
    public func suggested(for id: ActionID) -> HotkeyBinding? {
        guard let action = center.catalog.action(id), isBindable(action), let key = action.suggestedKey else { return nil }
        return HotkeyBinding(key, hold: startsHeld(id))
    }
    /// 新绑定默认按住还是按一下。
    public func startsHeld(_ id: ActionID) -> Bool {
        guard let action = center.catalog.action(id), action.triggers.contains(.hold) else { return false }
        return action.prefersHold || !action.triggers.contains(.press)
    }

    /// 只检查不生效，返回这一批里哪些会失败；空表示都可以。单项检查传一项即可。
    /// 按「整批改完之后」判断冲突，因此互换、依次让位都算可行，与 `apply` 用同一份判断。
    /// 系统是否接受要到真正注册时才知道。
    public func preview(_ changes: [ActionID: HotkeyBinding?]) -> [ActionID: BindFailure] { plan(changes).failed }

    // MARK: 修改

    /// 改一项：先注册新键，成功后才释放旧键；任何失败都保留原绑定。动作当前不可用时只存偏好，不注册。
    /// 对有冲突的动作传入原来的组合即为重试。
    public func bind(_ id: ActionID, to new: HotkeyBinding) throws(BindFailure) {
        if let failure = apply([id: new])[id] { throw failure }
    }
    public func clear(_ id: ActionID) { _ = apply([id: nil]) }
    /// 还原为描述里的建议键；没有建议键即清除。
    public func restoreSuggested(_ id: ActionID) throws(BindFailure) {
        if let binding = suggested(for: id) { try bind(id, to: binding) } else { clear(id) }
    }
    /// 批量修改：失败项保留原值并返回原因，其余生效。值为 nil 表示清除。
    /// 某项被系统拒绝而退回原键时，若原键已让给同批另一项，那一项也一并退回并报告。
    public func apply(_ changes: [ActionID: HotkeyBinding?]) -> [ActionID: BindFailure] {
        var (table, failed) = plan(changes)
        if failed.count == changes.count { return failed }
        isRecording = false
        for id in changes.keys { failures[id] = nil }   // 用户亲自处理过，允许再试一次
        var refused: [ActionID: BindFailure] = [:]
        while let (id, error) = align(to: table) {      // 每轮至少多退回一项，必然结束
            refused[id] = .rejected(error)
            (table, failed) = plan(changes, refused: refused)
        }
        // 重试原组合又被拒绝：绑定没变，但不能当成功。
        for id in changes.keys where failed[id] == nil { failed[id] = failures[id].map(BindFailure.rejected) }
        bindings = table
        persist(bindings); self.changes.send()
        return failed
    }
    /// 截图准备和等待框选期间，非激活面板可能被别的进程拿走键盘。只临时接管 Esc，不改保存的绑定。
    public func reserveSelectionEscape(_ cancel: @escaping @MainActor () -> Void) -> Subscription? {
        let key = KeyCombo(53)
        guard isStarted, !isWithdrawn, !registrar.reserved.contains(key) else { return nil }
        do throws(HotkeyRejection) {
            try registrar.register(key) { down in if down { cancel() } }
        } catch { return nil }  // 已占用时继续由选区窗口本身处理
        let lease = Subscription { [registrar] in registrar.unregister(key) }
        selectionEscape = lease
        return lease
    }

    // MARK: 暂停与核对

    public func isPaused(_ component: ComponentID) -> Bool { paused.contains(component) }
    /// 整体暂停或恢复一个组件的全局键。绑定不动；恢复时按原绑定重新注册，注册不上的记为冲突。
    public func setPaused(_ isPaused: Bool, for component: ComponentID) {
        guard isPaused != paused.contains(component) else { return }
        if isPaused { paused.insert(component) } else { paused.remove(component) }
        persistPauses(paused)
        refresh()
        changes.send()   // 没有键因此注册或撤下时，状态也变了
    }
    /// 领一个占用，期间全部全局键撤下，可叠加；全部凭据结束后恢复。
    public func pauseAll() -> Subscription {
        holds += 1
        refresh()
        return Subscription { [weak self] in self?.holds -= 1; self?.refresh() }
    }
    /// 重新核对：重读系统保留键，记了失败的绑定各再试一次。已经注册成功的不动，后来落进保留键也不撤：
    /// 只是来看一眼，不能让一个原本能用的键变得不能用。
    public func recheck() {
        guard isStarted, !isWithdrawn else { return }
        var reserved: Set<KeyCombo>?, hasChanged = false
        for (id, old) in failures.sorted(by: { $0.key < $1.key }) {
            guard shouldRegister(id), let binding = bindings[id] else { continue }
            do throws(HotkeyRejection) { try restore(id, binding, &reserved); failures[id] = nil } catch {
                if error == old { continue }
                failures[id] = error
            }
            hasChanged = true
        }
        if hasChanged { changes.send() }
    }
    /// 锁屏、休眠或丢失按键状态时安全结束按住的会话，不提交。
    public func releaseHeld() { held.keys.forEach(endHold) }

    // MARK: 内部

    /// 算出整批改完之后的绑定表。失败项退回原值，可能又与同批别的项冲突，所以反复查到不再新增失败。
    private func plan(_ changes: [ActionID: HotkeyBinding?], refused: [ActionID: BindFailure] = [:])
        -> (table: [ActionID: HotkeyBinding], failed: [ActionID: BindFailure]) {
        var failed = refused, reserved: Set<KeyCombo>?
        for (id, binding) in changes where failed[id] == nil {
            if let binding { failed[id] = refusal(of: id, binding, &reserved) }
        }
        while true {
            var table = bindings
            for (id, binding) in changes where failed[id] == nil { table[id] = binding }
            let clash = changes.keys.sorted().lazy.filter { failed[$0] == nil }.compactMap { id -> (ActionID, ActionID)? in
                guard let combo = table[id]?.combo else { return nil }
                // 功能已经删掉的不算：它不会注册，也没有哪一行能清除。
                return table.keys.sorted().first { $0 != id && table[$0]?.combo == combo && self.center.catalog.action($0) != nil }.map { (id, $0) }
            }.first
            guard let (id, other) = clash else { return (table, failed) }
            failed[id] = .usedBy(other)
        }
    }
    /// 与别的绑定无关的拒绝理由。
    /// - Parameter reserved: 系统保留键，用到时才读，同一批只读一次。
    private func refusal(of id: ActionID, _ binding: HotkeyBinding, _ reserved: inout Set<KeyCombo>?) -> BindFailure? {
        guard let action = center.catalog.action(id), isBindable(action), action.triggers.contains(binding.hold ? .hold : .press),
              binding.combo.isAllowedGlobally else { return .notAllowed }
        if let fixed = center.catalog.actions.first(where: { $0.scope != .global && $0.suggestedKey == binding.combo }) { return .fixedKey(fixed.id) }
        let taken = reserved ?? registrar.reserved
        reserved = taken
        return taken.contains(binding.combo) ? .reservedBySystem : nil
    }

    /// 可用性、录入、占用、暂停，任何一个变了都从这里重新对齐，不各自注册或注销。
    private func refresh() {
        if isWithdrawn { selectionEscape?.cancel() }
        if isStarted { _ = align(to: bindings) }
    }
    private var isStarted: Bool { subscription != nil }
    /// 该不该向系统注册，只在这里判断。
    private func shouldRegister(_ id: ActionID) -> Bool { !isWithdrawn && !isReleased(id) }
    /// 全部暂时撤下：正在录入，或有人领着占用。失败记录留着，结束后不重复去试。
    private var isWithdrawn: Bool { isRecording || holds > 0 }
    /// 只撤这一个：组件停用、缺少能力、组件说现在不接受，或所属组件被暂停。失败记录作废，恢复时重新试一次。
    private func isReleased(_ id: ActionID) -> Bool { isOwnerPaused(id) || outage(of: id) != nil }
    private func isOwnerPaused(_ id: ActionID) -> Bool { center.catalog.owner(of: id).map(paused.contains) ?? false }
    /// 会话条件与占用不影响注册，按下时再判断。
    private func outage(of id: ActionID) -> ActionError? {
        center.availability(of: id, kind: nil, from: .hotkey).flatMap { Self.releasesKey($0) ? $0 : nil }
    }

    /// 让系统注册与 `table` 一致。新键被系统拒绝时停下并返回那一项；原有绑定被拒绝只记入 `failures`。
    private func align(to table: [ActionID: HotkeyBinding]) -> (ActionID, HotkeyRejection)? {
        let before = (registered, failures)
        // 全部对齐完才通知一次：没变就不惊动界面，听到通知的人读到的也总是对齐后的结果。
        defer { if before != (registered, failures) { changes.send() } }
        var reserved: Set<KeyCombo>?
        // 通常等新键注册成功才放旧键；只有旧键要让给别人时才提前放。
        for (id, old) in registered where table[id]?.combo != old.combo {
            if table[id] == nil || table.values.contains(where: { $0.combo == old.combo }) { unregister(id) }
        }
        for (id, binding) in table.sorted(by: { $0.key < $1.key }) {
            guard shouldRegister(id) else {
                unregister(id)
                if failures[id] != nil, isReleased(id) { failures[id] = nil }
                continue
            }
            if registered[id] == binding || failures[id] != nil { continue }
            endHold(id)
            if registered[id]?.combo == binding.combo { registered[id] = binding; continue }
            let isKept = binding == bindings[id]
            do throws(HotkeyRejection) {
                // 新键刚在 plan 里查过；保存过的键要重查，规则和系统设置可能都变了。
                if isKept { try restore(id, binding, &reserved) } else { try register(id, binding) }
            } catch {
                if !isKept { return (id, error) }
                failures[id] = error
            }
        }
        return nil
    }
    private static func releasesKey(_ reason: ActionError) -> Bool {
        switch reason {
        case .disabled, .missing, .notAccepted: true
        default: false
        }
    }
    /// 注册一个保存过的绑定，先按现在的规则重查一遍。
    private func restore(_ id: ActionID, _ binding: HotkeyBinding, _ reserved: inout Set<KeyCombo>?) throws(HotkeyRejection) {
        if refusal(of: id, binding, &reserved) != nil { throw .reserved }
        try register(id, binding)
    }
    private func register(_ id: ActionID, _ binding: HotkeyBinding) throws(HotkeyRejection) {
        try registrar.register(binding.combo) { [weak self] down in self?.handle(id, down) }
        if let old = registered[id] { registrar.unregister(old.combo) }
        registered[id] = binding
    }
    private func unregister(_ id: ActionID) {
        endHold(id)
        guard let old = registered.removeValue(forKey: id) else { return }
        registrar.unregister(old.combo)
    }

    // MARK: 按下与松开

    private func handle(_ id: ActionID, _ down: Bool) {
        guard let binding = registered[id] else { return }
        if down {
            if let lost = held[id] {
                // 没收到松开又来一次按下：上次的松开丢了，不知道何时该停，所以取消而不是提交。这一次只用来收场，不接着开始。
                endHold(id)
                if center.sessions.contains(where: { $0.id == lost }) { return }
            }
            let target = center.catalog.action(id)?.usesTarget == true ? target() : nil
            let call = Invocation(action: id, source: .hotkey, target: target, trigger: binding.hold ? .hold : .press)
            if binding.hold { held[id] = call.id }
            // 必须同步登记会话，「松开」紧随其后到达时才找得到它；失败由命令中心统一提示。
            if (try? center.start(call)) == nil { held[id] = nil }
        } else if let call = held.removeValue(forKey: id) {
            center.control(.finish, session: call)
        }
    }
    private func endHold(_ id: ActionID) { if let call = held.removeValue(forKey: id) { center.cancel(call) } }
    private func watchEvents() {
        heldSubscription = held.isEmpty ? nil : events?.observe { [weak self] event in
            switch event {
            case .locked, .willSleep: self?.releaseHeld()
            default: break
            }
        }
    }
}

extension KeyCombo {
    /// 至少含 ⌘、⌥、⌃ 之一，或是功能键。单独的文字键与 ⇧+文字键不允许做全局键（CTL-03）。
    public var isAllowedGlobally: Bool {
        !modifiers.isDisjoint(with: [.command, .option, .control]) || Self.functionKeys.contains(keyCode)
    }
    /// kVK_F1…kVK_F20，数值取自 HIToolbox/Events.h。
    private static let functionKeys: Set<UInt16> =
        [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
    /// 帮助、Home、End、翻页、向后删除与方向键，同样取自 Events.h。
    private static let navigationKeys: Set<UInt16> = [114, 115, 116, 117, 119, 121, 123, 124, 125, 126]
    /// 系统给这些键的事件总是带着 fn 标记；126 以上是调度中心等专用键。
    static func carriesFunctionFlag(_ keyCode: UInt16) -> Bool {
        functionKeys.contains(keyCode) || navigationKeys.contains(keyCode) || keyCode > 126
    }
}
