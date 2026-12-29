import CoreGraphics
import Contracts
import Foundation
import Words

/// 记录复制的内容，并把它放回剪贴板。
@MainActor public final class HistoryComponent: Component {
    public nonisolated static let manifest = ComponentManifest(
        id: "clipboard.history", title: name("历史"), enabledByDefault: false,
        actions: [
            ActionDescriptor(id: "clipboard.history.open", title: name("剪贴板历史"), aliases: synonyms("复制历史、粘贴历史、复制记录"), symbol: "clipboard",
                             onRepeat: .reveal, effects: [.writesClipboard], placement: .init(.more, 20), failureTitle: tr("没有打开剪贴板历史")),
            ActionDescriptor(id: "clipboard.history.pause", title: name("暂停记录"), aliases: synonyms("暂停剪贴板历史"), symbol: "pause",
                             entries: [.menu, .search], role: .whileLive, placement: .init(.more, 21), failureTitle: tr("没有暂停记录")),
            ActionDescriptor(id: "clipboard.history.resume", title: name("继续记录"), aliases: synonyms("恢复剪贴板历史"), symbol: "play",
                             entries: [.menu, .search], role: .whileLive, placement: .init(.more, 22), failureTitle: tr("没有继续记录")),
            // 快捷键页因此只列两行可设键的动作（画板 ClipSettings）。
            ActionDescriptor(id: "clipboard.history.toggle", title: name("暂停或继续记录"), symbol: "playpause",
                             entries: [.hotkey], placement: .init(.more, 23), failureTitle: tr("没有切换记录状态")),
            ActionDescriptor(id: "clipboard.history.watch", title: name("开始记录"), symbol: "clipboard",
                             entries: [.resume], effects: [.readsClipboard], placement: .init(.more, 24)),
            ActionDescriptor(id: "clipboard.history.clear", title: name("清除剪贴板历史"), symbol: "trash",
                             entries: [.settings], placement: .init(.more, 25), failureTitle: tr("没有清除剪贴板历史")),
            .fixedKey("clipboard.history.key.copy", tr("复制"), in: scope, Keys.copy),
            .fixedKey("clipboard.history.key.copyPlain", tr("复制为纯文本"), in: scope, Keys.copyPlain),
            .fixedKey("clipboard.history.key.edit", tr("编辑"), in: scope, Keys.edit),
            .fixedKey("clipboard.history.key.favorite", tr("收藏"), in: scope, Keys.favorite),
            .fixedKey("clipboard.history.key.delete", tr("删除"), in: scope, Keys.delete),
            .fixedKey("clipboard.history.key.more", tr("更多动作"), in: scope, Keys.more, isListed: false),
        ],
        optional: [Capability.preferences.id, Capability.dataFolder.id, Capability.prompts.id, Capability.notices.id, Capability.reveal.id, Capability.files.id,
                   Capability.imageFiles.id, Capability.handoff.id, Capability.systemEvents.id, Capability.historyEnvironment.id, Capability.clipboardBorrow.id],
        background: tr("记录复制的内容，暂停或锁屏时停止"), storedData: [tr("复制过的文本、网址、图片和文件引用")], settingsVersion: 2, symbol: "clipboard",
        resume: "clipboard.history.watch", data: [DataDeclaration(kind: .content, title: tr("剪贴板历史"), clear: "clipboard.history.clear")],
        scopeTitles: [scope: tr("剪贴板历史")])
    nonisolated static let scope: ScopeID = "clipboard.history.panel"
    enum Keys {
        static let copy = KeyCombo(36), copyPlain = KeyCombo(36, .shift), edit = KeyCombo(14, .command), favorite = KeyCombo(2, .command)
        static let delete = KeyCombo(51, .command), more = KeyCombo(40, .command)
    }

    /// 从上到下取第一个成立的。`closed` 是还没开过库，`notOpened` 是库没开成，过后会再试。
    /// `diskLow`、`diskFull` 是上一次没存下，下一次复制照样会试。
    enum State: Equatable {
        case needsConsent, closed, unreadable, notOpened(isFull: Bool), noAccess, paused, locked, diskLow, diskFull, recording
        /// 正留意着复制。
        var isWatching: Bool { [.diskLow, .diskFull, .recording].contains(self) }
    }

    private let owner: Owner
    private let preferences: (any Preferences)?, environment: HistoryEnvironment?, dataFolder: (any DataFolder)?
    private let borrow: (any ClipboardBorrow)?
    private let prompts: (any Prompts)?, notices: (any Notices)?, reveal: (any Revealing)?
    private let handoff: (any ActionHandoff)?, imageFiles: (any ImageFiles)?, systemEvents: (any SystemEvents)?

    /// 设置区与面板据此重读：状态、设置、记录有变。
    let changes = ChangeSignal()
    private(set) var settings: HistorySettings
    private let generation = Generation()
    /// 测试用，开库之前设。
    var faults = StoreFaults()
    /// 测试换成不显示的。
    var makePanel: (HistoryPanelModel) -> any HistoryPanelShowing = { HistoryPanel($0) }

    private var store: HistoryStore?, recording: Hold?, events: Subscription?, revoked: Subscription?
    private(set) var sampler: Sampler?
    private var isLocked = false, isAsleep = false
    /// 库没升好时按的暂停或继续，偏好还没存下。库一开好就补存，不然下次启动又变回去。
    private var isPauseUnsaved = false
    private enum Opening { case no, done, failed(StoreError) }
    private var opening = Opening.no
    /// 全部删除了，还没能重新建好库：条数是零，不是说不准。
    private var isEmptied = false
    /// `refresh()` 落定的那一份：说「正在记录」时采样器一定在跑。
    private(set) var state = State.needsConsent
    /// 该记录却没在记录时，借切换应用的时机复查；正在记录时顺带发现权限被收回。
    private var recheck: Subscription?, isRetrying = false
    private var nextExpiry: Date?
    /// 同一原因的提示，下次成功入库、清除或改设置之前只出一次。
    private var told: Set<Trouble> = []
    /// 上一次没存下是因为磁盘。`looks` 用来认出过时的余量：看的时候又复制过，以那一次的为准。
    private enum Shortage { case low, full }
    private var shortage: Shortage?, looks = 0
    private(set) var jobs: [UUID: Task<Void, Never>] = [:]
    /// 正在用库的几处。设置区发起的不在 `jobs` 里，停用时也要等它们。
    private var inFlight = 0, onIdle: [CheckedContinuation<Void, Never>] = []
    /// 按条件清理时上一次叫面板与设置区重读的时刻。
    private var refreshed: ContinuousClock.Instant?
    /// 正在整理库文件的那一次，别处一要用库就叫它停下；正在取的那一页，有新的来就不要了。
    private var rewriting: Halt?, searching: Halt?
    private var panel: (any HistoryPanelShowing)?, model: HistoryPanelModel?
    private var waiting: [UUID: AsyncStream<Void>.Continuation] = [:]

    public init(context: ComponentContext) throws(ActionError) {
        owner = context.owner
        preferences = try? context.service(.preferences); environment = try? context.service(.historyEnvironment)
        borrow = try? context.service(.clipboardBorrow)
        dataFolder = try? context.service(.dataFolder); prompts = try? context.service(.prompts)
        notices = try? context.service(.notices); reveal = try? context.service(.reveal)
        handoff = try? context.service(.handoff); imageFiles = try? context.service(.imageFiles)
        systemEvents = try? context.service(.systemEvents)
        settings = preferences.map(HistoryDesk.load) ?? HistorySettings()
        state = current
    }
    /// 暂停着也恢复：以暂停态待着，菜单才有「已暂停」与「继续记录」。
    public static func wantsResume(_ probe: ResumeProbe) -> Bool { HistoryDesk.load(probe.preferences).consentedAt != nil }

    // MARK: 动作

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch call.action {
        case "clipboard.history.open": try await open()
        case "clipboard.history.pause": try await changePaused(true, from: call.source)
        case "clipboard.history.resume": try await changePaused(false, from: call.source)
        case "clipboard.history.toggle":
            // 后台恢复还没轮到就按了快捷键。
            if settings.consentedAt != nil, !isOpen { try await begin() }
            try setPaused(!settings.isPaused, from: call.source)
        case "clipboard.history.watch":
            // 同意可能是实例建好之后才在设置区或首次打开窗里给的。
            if settings.consentedAt == nil { reload() }
            guard settings.consentedAt != nil else { return .empty }
            // 库读不出来不在启动时弹窗，设置区与面板会说。
            do throws(ActionError) { try await begin() } catch { if state != .unreadable { throw error } }
        case "clipboard.history.clear":
            // 库坏了或磁盘满了开不了，照样能清。
            do throws(ActionError) { try await begin() } catch { if !isReady || !owner.isActive { throw error } }
            guard let prompts else { throw .missing(Capability.prompts.id) }
            // 磁盘满着时数不出条数，不等于读不出来。
            let summary = try? await summary()
            if let summary, summary.count == 0, !summary.isUnreadable { return .empty }
            guard let scope = await HistoryQuestions.clear(summary, prompts) else { throw .cancelled }
            try await clear(scope)
        default: throw .notAccepted
        }
        return .empty
    }
    public func availability(of action: ActionID) -> ActionError? {
        switch action {
        case "clipboard.history.pause": !settings.isPaused && (state.isWatching || [.closed, .locked].contains(state)) ? nil : .stale
        case "clipboard.history.resume": settings.consentedAt != nil && settings.isPaused ? nil : .stale
        case "clipboard.history.toggle": settings.consentedAt != nil ? nil : .stale
        default: nil
        }
    }
    public func control(_ control: SessionControl, session: InvocationID) { if control == .reveal { panel?.show() } }
    public var holdings: [Holding] {
        switch state {
        case .recording, .locked: [Holding(title: tr("剪贴板历史"), symbol: "clipboard", count: 0, action: "clipboard.history.pause", detail: tr("正在记录"))]
        case .diskLow, .diskFull: [Holding(title: tr("剪贴板历史"), symbol: "clipboard", count: 0, action: "clipboard.history.pause", detail: tr("没有在记录"))]
        case .paused: [Holding(title: tr("剪贴板历史"), symbol: "clipboard", count: 0, action: "clipboard.history.resume", detail: tr("已暂停"))]
        default: []
        }
    }
    public var activities: [Activity] {
        func activity(_ state: Activity.State, _ control: ActionID, _ detail: String = tr("复制时")) -> [Activity] {
            [Activity(id: "clipboard.history.recording", title: tr("记录剪贴板"), symbol: "clipboard", detail: detail, state: state, control: control)]
        }
        return switch state {
        case .recording: activity(.listening, "clipboard.history.pause")
        case .diskLow, .diskFull: activity(.listening, "clipboard.history.pause", tr("没有在记录"))     // 存不下，监听还开着
        case .paused: activity(.paused, "clipboard.history.resume")
        default: []
        }
    }

    // MARK: 记录状态

    private var current: State {
        if settings.consentedAt == nil { return .needsConsent }
        switch opening {
        case .no: return .closed
        case .failed(.unreadable): return .unreadable
        case .failed(let error): return .notOpened(isFull: error == .full)
        case .done: break
        }
        if environment?.feed.access != .allowed { return .noAccess }
        if settings.isPaused { return .paused }
        if isLocked || isAsleep { return .locked }
        return switch shortage { case .low: .diskLow; case .full: .diskFull; case nil: .recording }
    }
    /// 库归它管，设置区不要自己去开。开始开库就是真，直到这个实例没了。
    var isReady: Bool { store != nil }
    /// 库真的开好了。正在开、没开成都是假。
    var isOpen: Bool { if case .done = opening { true } else { false } }
    /// 假就是正在停止，或没停干净：库还在它手里，却不能再叫它做事。
    var isActive: Bool { owner.isActive }

    /// 开库、开始监听，再在后台清到期：几万条到期时，不能等删完才开始记。已经开始就只重试没开成的库。
    func begin() async throws(ActionError) {
        guard let environment else { throw .missing(Capability.historyEnvironment.id) }
        if store == nil {
            guard let dataFolder else { throw .missing(Capability.dataFolder.id) }
            let folder = try dataFolder.url(.content)
            // 设置区可能正短暂开着同一个库，或正在清空它。
            HistoryDesk.makeWay(folder)
            await Turn.take(folder)
            defer { Turn.pass(folder) }
            try owner.checkActive()
            if store == nil {
                // 关着时数据可能已经由宿主整个清掉，上次没清完的事跟着过去了。
                if !HistoryStore.exists(in: folder) { HistoryDesk.forgetFailure(folder) }
                let store = HistoryStore(folder: folder, generation: generation, faults: faults)
                self.store = store
                // 一开始停用就叫停，不等 `shutdown()`：运行时先等在途的调用结束，而清除可能正是其中一个。
                revoked = owner.onRevoke { store.stopping.set() }
                events = systemEvents?.observe { [weak self] in self?.hear($0) }
                sampler = Sampler(environment, generation, borrow) { [weak self] in self?.tick() } take: { [weak self] in await self?.take($0) ?? .settled }
            }
        }
        defer { refresh() }
        let isFirst = !isOpen
        let seed = preferences.flatMap(HistoryDesk.read)?.settings.policy
        switch try await run(tr("打开剪贴板历史"), { store throws(StoreError) in try await store.open(seed) }) {
        case .success(let policy):
            // 早就开着的不用再看，之后用户可能又改过。
            if !isOpen {
                opening = .done; isEmptied = false
                follow(policy)
                keep(policy)
            }
        case .failure(let error): opening = .failed(error); throw error.shown
        }
        background {
            try? await $0.sweep()
            guard isFirst else { return }
            _ = try? await $0.use(tr("核对图片文件")) { store throws(StoreError) in try await store.removeOrphans() }
            await $0.rewrite()
        }
    }
    /// 旧版升上来的库要整个重写一遍才能归还空间。要占住存储很久，所以没有别的活时才做；被打断了就等下次开库。
    private func rewrite() async {
        guard inFlight == 0, panel == nil, sampler?.working == nil else { return }
        let halt = Halt()
        // 没做成历史照样能用，不能因此说读不出来。
        _ = try? await run(tr("整理历史"), yielding: halt) { store in try? await store.rewrite(halt) }
    }
    /// 库里的策略才是真的。偏好由调用的人写回。
    func follow(_ policy: Policy) { settings.policy = policy }
    private func keep(_ policy: Policy) { preferences.map { HistoryDesk.keep(policy, isPaused: isPauseUnsaved ? settings.isPaused : nil, in: $0) } }
    /// 偏好在别处改过。库开着时，策略仍以库里的为准。
    private func reload() {
        guard let preferences else { return }
        let policy = settings.policy
        settings = HistoryDesk.load(preferences)
        if isOpen { follow(policy); HistoryDesk.keep(policy, in: preferences) }
    }
    /// 盘上还是旧格式的库，没升级之前不能存新格式的偏好。
    private var awaitsUpgrade: Bool { !isOpen && (try? dataFolder?.url(.content)).map(HistoryStore.isOld) == true }
    /// 重新算一遍状态；访问设置、锁屏、暂停变了都到这里。停用之后不再动。
    func refresh() {
        guard owner.isActive else { return }
        let old = state, runs = current.isWatching
        state = current
        if let sampler, runs != sampler.isRunning {
            if runs {
                recording = owner.ledger.hold(label: tr("记录剪贴板"), for: owner)
                sampler.start()
            } else {
                sampler.stop()
                recording?.release(); recording = nil
            }
        }
        let waits = switch state { case .noAccess, .notOpened: true; default: state.isWatching }
        if waits != (recheck != nil) { recheck = waits ? environment?.frontApps.observe { [weak self] _ in self?.look() } : nil }
        guard state != old else { return }
        changes.send()
        handoff?.changes.send()
    }
    /// 用户多半刚从系统设置回来，或刚腾出磁盘。不为此设定时器。
    private func look() {
        if case .notOpened = state { retry() } else { refresh() }
    }
    func retry() {
        guard !isRetrying, owner.isActive else { return }
        isRetrying = true
        background { try? await $0.begin(); $0.isRetrying = false }
    }
    private func hear(_ event: SystemEvent) {
        switch event {
        case .locked: isLocked = true
        case .unlocked: isLocked = false
        case .willSleep: isAsleep = true
        case .didWake: isAsleep = false
        case .displaysChanged: return
        }
        refresh()
        guard event == .unlocked || event == .didWake else { return }
        if case .notOpened = state { retry() } else { background { try? await $0.sweep() } }
    }
    /// 库开着时用这个；没开过的走 `changePaused`。
    func setPaused(_ isPaused: Bool, from entry: EntryID) throws(ActionError) {
        try hold(isPaused)
        try savePaused(entry)
    }
    /// 同上，只是库还是旧格式时先升级再存。
    func changePaused(_ isPaused: Bool, from entry: EntryID) async throws(ActionError) {
        try hold(isPaused)
        if awaitsUpgrade { try await begin() }
        try savePaused(entry)
    }
    /// 存不下也先停住：宁可下次启动又开始记，也不能现在还在记。
    private func hold(_ isPaused: Bool) throws(ActionError) {
        if let reason = availability(of: isPaused ? "clipboard.history.pause" : "clipboard.history.resume") { throw reason }
        settings.isPaused = isPaused; isPauseUnsaved = true
        if isPaused { generation.advance() }
        refresh()
    }
    private func savePaused(_ entry: EntryID) throws(ActionError) {
        let isPaused = settings.isPaused
        try preferences?.save(settings)
        isPauseUnsaved = false
        // 用快捷键时别处看不到发生了什么。
        if entry == .hotkey { notices?.show(Notice(title: isPaused ? tr("已暂停记录") : tr("已继续记录"), tone: .done, key: "state"), onButton: nil) }
    }
    /// 「去允许」：系统还肯问就当面试读一次，不肯就去系统设置。
    func allowAccess() async {
        guard let feed = environment?.feed else { return }
        if feed.access == .asks { await HistoryConsent.tryReading(feed) }
        if feed.access != .allowed { feed.openPrivacySettings() }
        refresh()
    }

    // MARK: 入库

    private enum Trouble: Hashable { case tooLarge, favoritesFillBytes, favoritesFillCount, low, full, failed }

    private func take(_ change: Sampler.Change) async -> Sampler.Outcome {
        guard let environment else { return .settled }
        guard environment.feed.access == .allowed else { refresh(); return .settled }
        if let recorded = change.recorded {
            await retract(recorded, ifMarkedAt: change.count, environment.feed)
            return .settled
        }
        let excluded = Set(settings.excluded.map(\.bundleID)), now = environment.now(), feed = environment.feed
        let folder = store?.folder      // 不问 `dataFolder`：它每次都建一遍目录，会占住主线程
        let result: Result<(kind: HistoryKind?, outcome: IngestOutcome, needsSweep: Bool, isLow: Bool)?, StoreError>
        do throws(ActionError) {
            result = try await run(tr("保存复制的内容")) { store throws(StoreError) in
                let read = await feed.snapshot(expecting: change.count) { Screening.judge($0, seen: change.sources, excluded: excluded) == .record }
                if read == .unsettled { return nil }
                // 读的时候又变了就放弃，下一次检查会看到新的。
                guard case .content(let snapshot) = read, let draft = Snapshot.sort(snapshot) else { return (nil, .skipped, false, false) }
                let free = folder.flatMap(environment.freeSpace)
                return (draft.kind, try await store.ingest(draft, now: now, generation: change.generation, free: free), (try? await store.needsSweep) ?? false, Quota.isLow(free))
            }
        } catch { return .settled }
        switch result {
        case .success(nil): return .unfinished
        case .success((let kind, .stored(let id), let needsSweep, let isLow)?):
            if let folder { HistoryDesk.noteWritten(folder) }
            // 一次复制最多顺带删一批，还超的在后台接着删。
            if needsSweep { background { try? await $0.sweep() } }
            // 余量仍不够、只更新了时间的，换成新内容还是存不下：说过的不再说，提示也留着。
            let isShort = shortage != nil && isLow
            if !isShort || shortage == .full { notices?.dismiss(key: "trouble") }
            told = isShort ? told.intersection([.low]) : []
            mark(isShort ? .low : nil)
            // 各类型保存的时间不同，新存的可能比已知的先到期。
            if let keep = kind.flatMap({ settings.limits.keep[$0] }) { nextExpiry = min(nextExpiry ?? .distantFuture, now.addingTimeInterval(keep)) }
            changes.send()
            return .recorded(.init(id: id, at: now))
        case .success((_, .refused(let reason), _, _)?):
            switch reason {
            case .diskLow(let canClean):
                // 写不进去的说法更重，存成之前不改口：那时按条件清理也删不动。
                if shortage != .full { mark(.low); tell(.low, canClean: canClean) }
            case .tooLarge: tell(.tooLarge)
            case .favoritesFillBytes: tell(.favoritesFillBytes)
            case .favoritesFillCount: tell(.favoritesFillCount)
            }
        case .success((_, .skipped, _, _)?), .success((_, .superseded, _, _)?), .failure(.superseded), .failure(.interrupted), .failure(.unreadable): break
        case .failure(.full):
            // 等结果时已经暂停或清空了，那次的不算。
            guard change.generation == generation.current else { return .settled }
            mark(.full)
            tell(.full)
        case .failure(.failed), .failure(.closed): tell(.failed)
        }
        return .settled
    }
    /// 有的应用写完内容才补上机密标记，计数不变。补上了就把刚记的那条删掉，不提示：与一开始就跳过的一样。
    private func retract(_ recorded: Sampler.Recorded, ifMarkedAt count: Int, _ feed: any PasteboardFeed) async {
        let isRemoved = try? await use(tr("保存复制的内容")) { store throws(StoreError) in
            guard let types = await feed.types(expecting: count), Screening.skips(types) else { return false }
            return try await store.retract(recorded.id, at: recorded.at)
        }
        if isRemoved == true { changes.send() }
    }
    private func mark(_ shortage: Shortage?) { looks += 1; self.shortage = shortage; refresh() }
    /// 磁盘剩余不够时重新看一眼，够了就回到正在记录。打开设置、面板，清理结束时叫；没有不够就不看。
    /// - Parameter isWritten: 刚刚写进去过，不再是已满，只看余量。
    func lookAtSpace(isWritten: Bool = false) {
        guard shortage == .low || shortage == .full && isWritten, let environment, let folder = store?.folder else { return }
        looks += 1
        let look = looks
        background { history in
            guard let isLow = try? await history.owner.run(tr("查看磁盘余量"), work: { Quota.isLow(environment.freeSpace(folder)) }, commit: { $0 }), look == history.looks else { return }
            history.mark(isLow ? .low : nil)
        }
    }
    /// - Parameter canClean: 历史自己腾得出差的那些；清光也不够就不给按钮，免得白删。
    private func tell(_ trouble: Trouble, canClean: Bool = false) {
        guard told.insert(trouble).inserted else { return }
        let policy = settings.policy, capacity = RowText.capacity(policy.megabytes ?? 0), copied = tr("已复制，但没有存进历史"), kept = tr("没有存进历史")
        let (title, detail, button): (String, String, String?) = switch trouble {
        case .favoritesFillBytes: (copied, tr("收藏占满了 \(capacity)"), tr("管理收藏"))
        case .favoritesFillCount: (copied, tr("收藏占满了 \(RowText.count(policy.count ?? 0))"), tr("管理收藏"))
        case .tooLarge: (copied, tr("这一项比 \(capacity) 还大"), nil)
        case .low: (kept, tr("磁盘剩余不到 1 GB"), canClean ? tr("清理历史…") : nil)
        case .full: (kept, tr("磁盘已满"), tr("清除历史…"))
        case .failed: (kept, tr("保存时出错"), nil)
        }
        notices?.show(Notice(title: title, detail: detail, tone: .warning, button: button, stays: true, key: "trouble")) { [weak self] in
            self?.notices?.dismiss(key: "trouble")
            if trouble == .full || trouble == .low { self?.goToClear() } else { self?.showPanel(onlyFavorites: true) }
        }
    }
    func goToClear() { reveal?.reveal(.feature("clipboard", anchor: "clear")) }

    // MARK: 到期

    /// 每次定时检查顺带比一次，不碰磁盘。
    private func tick() {
        guard let nextExpiry, let environment, environment.now() > nextExpiry else { return }
        self.nextExpiry = nil
        background { try? await $0.sweep() }
    }
    /// 清到期的，接着删没删完的。分批做，停用时做完手上这一批就停，剩下的下次开库接着清。
    func sweep() async throws(ActionError) {
        guard let environment else { return }
        let now = environment.now(), pace = HistoryDesk.sharing(try? dataFolder?.url(.content))
        let (removed, next) = try await use(tr("清理到期的记录")) { store throws(StoreError) in
            (try await store.sweep(now: now, pace), try await store.nextExpiry())
        }
        nextExpiry = next
        if removed > 0 { changes.send() }
    }

    // MARK: 给设置区与面板

    /// 在后台用库的唯一一处。停用后结果自动丢弃，`shutdown()` 会等在途的结束。
    /// - Parameter halt: 给了就是可有可无的活：别处一要用库，它就停下。
    private func run<T: Sendable>(_ purpose: String, yielding halt: Halt? = nil, _ work: @escaping @Sendable (HistoryStore) async throws(StoreError) -> T) async throws(ActionError) -> Result<T, StoreError> {
        guard let store else { throw .missing(Capability.dataFolder.id) }
        rewriting?.set(); rewriting = halt
        inFlight += 1
        defer {
            inFlight -= 1
            if inFlight == 0 { onIdle.forEach { $0.resume() }; onIdle = [] }
        }
        let result = try await owner.run(purpose, work: { () async -> Result<T, StoreError> in
            do throws(StoreError) { return .success(try await work(store)) } catch { return .failure(error) }
        }, commit: { $0 })
        // 用着用着读不出来了，或清除时没能重新建好：不再说在记录。
        if isOpen, case .failure(let error) = result, error == .unreadable || error == .closed { opening = .failed(error); refresh() }
        return result
    }
    func use<T: Sendable>(_ purpose: String, _ work: @escaping @Sendable (HistoryStore) async throws(StoreError) -> T) async throws(ActionError) -> T {
        let result = try await run(purpose, work)
        do throws(StoreError) { return try result.get() } catch { throw error.shown }
    }
    /// 面板发起的活儿都记在这里，停用时取消并等它们结束。
    func background(_ work: @escaping @MainActor (HistoryComponent) async -> Void) {
        guard owner.isActive else { return }
        let id = UUID()
        jobs[id] = Task { [weak self] in
            if let self { await work(self) }
            self?.jobs[id] = nil
        }
    }
    func summary() async throws(ActionError) -> HistorySummary {
        if case .failed(.unreadable) = opening { return HistorySummary(isUnreadable: true) }
        if isEmptied { return HistorySummary() }
        let now = now
        return try await use(tr("统计历史")) { store throws(StoreError) in try await store.summary(now: now) }
    }
    func usage() async throws(ActionError) -> Usage {
        if case .failed(.unreadable) = opening { return Usage(isUnreadable: true) }
        if isEmptied { return Usage() }
        let now = now
        return try await use(tr("统计历史")) { store throws(StoreError) in try await store.usage(now: now) }
    }
    /// 在现在的设置上改，不收整份：询问开着时用户可能刚按了暂停，那一下不能被盖掉。只改设置，不删东西。改策略要先写库，见 `apply`。
    func adopt(_ edit: (inout HistorySettings) -> Void) throws(ActionError) {
        try owner.checkActive()
        var new = settings
        edit(&new)
        new = new.normalized
        try preferences?.save(new)
        settings = new; isPauseUnsaved = false
        generation.advance()
        told = []
        refresh()
        changes.send()
    }
    /// 先写库再写偏好：写不进库就什么都不改；写进去就算生效。库要先开好。
    /// - Returns: 改紧之后要删几条。这里不删，由 `HistoryDesk` 在后台接着做；没删完的以后也会接着删。
    @discardableResult func apply(_ edit: (inout HistorySettings) -> Void) async throws(ActionError) -> Int {
        try owner.checkActive()
        var new = settings
        edit(&new)
        let policy = new.policy.normalized, now = now
        if policy == settings.policy { try adopt(edit); return 0 }
        // 按旧策略正在写的作废。
        generation.advance()
        let removing: Int
        do throws(ActionError) {
            (removing, nextExpiry) = try await use(tr("更改保存策略")) { store throws(StoreError) in
                (try await store.adopt(policy, now: now), try? await store.nextExpiry())
            }
        } catch { try ignoreStop(error); return 0 }
        follow(policy)
        try adopt(edit)
        return removing
    }
    /// 用户点了删除：已经看到、还没写完的复制不能再把删掉的写回来。
    func voidLateWrites() { generation.advance() }
    /// 跨批的删除，进度与停止归 `HistoryDesk` 管。
    /// - Parameters:
    ///   - clears: 用户按条件清的，不是改紧策略之后的。
    ///   - work: 每批之后叫一次第二个参数。
    func clean(clears: Bool, _ work: @escaping @Sendable (HistoryStore, @escaping @MainActor @Sendable () -> Void) async throws(StoreError) -> Void) async throws(ActionError) {
        var isWritten = false
        defer { refreshed = nil; changes.send(); lookAtSpace(isWritten: isWritten) }
        nextExpiry = try await use(tr("清理历史")) { [weak self] store throws(StoreError) in
            try await work(store) { self?.refreshWhileCleaning() }
            return try? await store.nextExpiry()
        }
        isWritten = true
        guard clears else { return }
        told = []
        notices?.dismiss(key: "trouble")
    }
    /// 面板每次都要重取已显示的，赶在它取完之前又叫就白取了，所以隔一会儿才叫一次。
    private func refreshWhileCleaning() {
        let now = ContinuousClock.now
        if let refreshed, now - refreshed < .milliseconds(200) { return }
        refreshed = now
        changes.send()
    }
    func clear(_ scope: ClearScope) async throws(ActionError) {
        try owner.checkActive()
        generation.advance()
        // 成功时带着的是：全部删掉了，却没能重新建好库的原因。
        let policy = settings.policy, result: Result<StoreError?, StoreError>
        do throws(ActionError) {
            result = try await run(tr("清除剪贴板历史")) { store throws(StoreError) in
                switch scope {
                case .unfavorited: try await store.clearUnfavorited(); return nil
                case .everything: return try await store.wipe(reopening: policy)
                }
            }
        } catch { return try ignoreStop(error) }
        switch (result, scope) {
        case (.success(let failure), .everything):
            opening = failure.map(Opening.failed) ?? .done; isEmptied = failure != nil; nextExpiry = nil
            keep(policy)
        case (.success, .unfavorited): break
        // 已经关了库，没能删干净。
        case (.failure(let error), .everything): opening = .failed(error); refresh(); throw error.shown
        case (.failure(let error), .unfavorited): throw error.shown
        }
        told = []
        notices?.dismiss(key: "trouble")
        if let folder = try? dataFolder?.url(.content) { HistoryDesk.forgetFailure(folder) }
        lookAtSpace(isWritten: true)
        refresh()
        changes.send()
    }
    /// 已经交给存储的写入，停用要等它做完，只是结果回不来，不算没做成；分批清的停在批与批之间，剩下多少设置区照实说。开始之前就停用的，先由 `checkActive()` 拦下。
    private func ignoreStop(_ error: ActionError) throws(ActionError) { if case .disabled = error { return } else { throw error } }

    /// 一次取全部，也打断不了。面板用 `page`。
    func rows(_ words: [String], _ kind: HistoryKind?, onlyFavorites: Bool) async throws(ActionError) -> [HistoryRow] {
        let now = now
        return try await use(tr("查找历史")) { store throws(StoreError) in try await store.rows(words, kind, onlyFavorites: onlyFavorites, now: now) }
    }
    /// 面板的一页。同时只有一次有用：又来一次，或面板关了，没查完的当场停下，抛 `.cancelled`，复制与收藏不必排在它后面等。
    /// - Parameters:
    ///   - last: 从它后面接着取，nil 是第一页。
    ///   - preread: 面板自己的那一个，第一次找不快的搜索先把库文件顺着读一遍。
    func page(_ words: [String], _ kind: HistoryKind?, onlyFavorites: Bool, after last: HistoryRow? = nil, atMost count: Int = 200, _ preread: Preread? = nil) async throws(ActionError) -> [HistoryRow] {
        let now = now, halt = Halt()
        searching?.set(); searching = halt
        let rows = try await use(tr("查找历史")) { store throws(StoreError) in
            try await store.rows(words, kind, onlyFavorites: onlyFavorites, now: now, after: last, atMost: count, halt: halt, preread: preread)
        }
        // 刚查完就过时的也不算。
        if halt.isSet { throw .cancelled }
        return rows
    }
    /// 连同哪些文件已经不在：只在选中时查。
    func detail(_ id: Int64) async -> (HistoryDetail, missing: Set<URL>, CGImage?)? {
        guard let environment else { return nil }
        let found = try? await use(tr("预览一条历史")) { store throws(StoreError) -> (HistoryDetail, Set<URL>, CGImage?)? in
            guard let detail = try await store.detail(id) else { return nil }
            return (detail, Set(detail.files.filter { !environment.fileExists($0) }), detail.kind == .image ? await store.thumbnail(id, fitting: Blobs.thumbnail) : nil)
        }
        return found ?? nil
    }
    func thumbnail(_ id: Int64) async -> CGImage? {
        (try? await use(tr("读取缩略图")) { store throws(StoreError) in await store.thumbnail(id, fitting: 88) }) ?? nil
    }
    func setFavorite(_ id: Int64, _ isFavorite: Bool) async throws(ActionError) {
        let now = now
        // 刚取消收藏的可能是最早到期的那条，所以重新取；取不到不算没改成。不在这里清理：积压多时要删很久，面板得一直等着。
        let next = try await use(tr("更改收藏")) { store throws(StoreError) in
            try await store.setFavorite(id, isFavorite, now: now)
            return try? await store.nextExpiry()
        }
        if let next { nextExpiry = next }
        changes.send()
    }
    func delete(_ id: Int64) async throws(ActionError) {
        generation.advance()
        try await use(tr("删除一条历史")) { store throws(StoreError) in try await store.delete([id]) }
        changes.send()
    }
    var now: Date { environment?.now() ?? Date() }

    /// 放回剪贴板。成功返回 nil。
    func copy(_ id: Int64, plain: Bool) async -> Copying.Refusal? {
        guard let environment, let sampler else { return .notWritten }
        let ready = try? await use(tr("读取一条历史")) { store throws(StoreError) in
            try await store.payload(id).map { Copying.items(for: $0, plain: plain, exists: environment.fileExists) }
        }
        switch ready ?? nil {
        case nil: return .notWritten
        case .failure(let reason): return reason
        case .success(let items):
            guard owner.isActive, await sampler.pauseWhileWriting({ await environment.feed.write(items) }) != nil else { return .notWritten }
            let now = now
            try? await use(tr("更新时间")) { store throws(StoreError) in try await store.touch(id, now: now) }
            return nil
        }
    }

    // MARK: 图片交给别的组件

    /// 哪个组件没开就没有哪一项。
    var imageActions: [ActionDescriptor] { imageFiles == nil ? [] : handoff?.actions(at: .resultPanel, for: .image, target: nil) ?? [] }
    /// 交出的是解码后的独立副本，之后删掉这条历史不影响已经打开的编辑或贴图。
    func hand(_ id: Int64, to action: ActionDescriptor) async -> Copying.Refusal? {
        let payload = try? await use(tr("读取一条历史")) { store throws(StoreError) in try await store.payload(id) }
        guard let handoff, let imageFiles, let payload, case .image(_, let original?) = payload,
              let image = try? await imageFiles.load(FileRef(original, grant: .ownExport)) else { return .imageUnreadable }
        defer { image.release() }
        // 先收起再执行，动作打开的窗口才能拿到焦点。
        panel?.close()
        do throws(ActionError) {
            try await handoff.perform(action.id, at: .resultPanel, input: .image(image), version: nil, target: nil).release()
        } catch {
            let text: String? = switch error {
            case .cancelled, .disabled(owner.component), .failed(.told, _): nil
            case .failed(_, let text), .needsSetup(let text): text
            case .needsPermission(let permission): tr("需要「\(permission.shortName)」权限")
            default: tr("这个功能现在不可用")
            }
            if let text { notices?.show(Notice(title: action.failureTitle ?? tr("没有完成"), detail: text, tone: .warning, key: "handoff"), onButton: nil) }
        }
        return nil
    }

    // MARK: 面板

    private func open() async throws(ActionError) {
        guard let preferences else { throw .missing(Capability.preferences.id) }
        if settings.consentedAt == nil {
            guard let prompts else { throw .missing(Capability.prompts.id) }
            let folder = try? dataFolder?.url(.content), clock = environment?.now
            func desk(_ preferences: any Preferences) -> HistoryDesk { HistoryDesk(live: self, preferences: preferences, folder: folder, now: { clock?() ?? Date() }) }
            guard try await HistoryConsent.confirm(prompts, preferences, environment, desk) else { throw .cancelled }
            reload()
        }
        try await begin()
        if Task.isCancelled { throw .cancelled }
        showPanel(onlyFavorites: false)
        let id = UUID(), (closed, end) = AsyncStream<Void>.makeStream()
        waiting[id] = end
        for await _ in closed { break }
        waiting[id] = nil
        try owner.checkActive()
        if Task.isCancelled { panel?.close(); throw .cancelled }
    }
    private func showPanel(onlyFavorites: Bool) {
        guard owner.isActive, isOpen else { return }
        if panel == nil {
            let model = HistoryPanelModel(self), panel = makePanel(model)
            model.onFinish = { [weak panel] in panel?.close() }
            panel.onClose = { [weak self] in
                self?.searching?.set()
                self?.model?.close()
                self?.model = nil; self?.panel = nil
                self?.waiting.values.forEach { $0.yield() }
            }
            self.model = model; self.panel = panel
            model.open()
        }
        if onlyFavorites { model?.showFavorites() }
        panel?.show()
    }

    // MARK: 结束

    public func shutdown() async throws(ActionError) {
        generation.advance()
        events = nil; recheck = nil
        sampler?.stop()
        panel?.close()
        for key in ["trouble", "state", "handoff"] { notices?.dismiss(key: key) }
        let running = Array(jobs.values)
        running.forEach { $0.cancel() }
        await sampler?.finish()
        for job in running { await job.value }
        if inFlight > 0 { await withCheckedContinuation { onIdle.append($0) } }
        await store?.close()
        recording?.release(); recording = nil
    }
}
