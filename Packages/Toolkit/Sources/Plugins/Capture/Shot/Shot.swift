import AppKit
import Contracts
import Selection
import Words

/// 一次截图：从选区出现，到复制、保存、交出去或取消。
@MainActor final class Shot {
    struct Services {
        let owner: Owner, selection: any SelectionService, clipboard: any Clipboard
        let files: (any ImageFiles)?, handoff: (any ActionHandoff)?
    }
    private enum Outcome { case done(Content), retake(SelectionOptions.Delay) }

    private let services: Services
    private var session: (any SelectionSession)?, toolbar: ShotToolbar?
    /// 下一次确认要做的事。按回车不经过工具栏，所以平时总是「复制」。
    private var choice = Tool.Choice.copy
    /// 保存面板开着。选好位置之后的编码与写盘不算：那时本应用没有窗口，激活只会抢走用户正在用的键盘。
    private var isChoosingPlace = false
    /// 没截到点定的窗口，而不是截到了却没交出去：再试同一扇多半还是不行，要重新选。
    private var isMissed = false
    /// 半秒后显示「正在复制」这类进度。
    private var progress: Task<Void, Never>?
    /// 留意失败原因所说的窗口是否已被换掉。
    private var staleness: Task<Void, Never>?

    init(_ services: Services) { self.services = services }

    func run(_ options: SelectionOptions) async throws(ActionError) -> Content {
        var options = options
        while true {
            switch try await use(try await services.selection.begin(options)) {
            case .done(let content): return content
            case .retake(let delay): options.delay = delay
            }
        }
    }
    /// 选区层被别的窗口抢走键盘时带回最前。
    /// - Returns: `note` 是否显示出来了（旁白也已念过）。倒计时、选保存位置与写文件、对方的窗口开着时选区层不在，写不出来。
    @discardableResult func reveal(note: String? = nil) -> Bool {
        // 保存面板开着时选区是让开的，要带回来的是面板。
        if isChoosingPlace { NSApp.comeForward(); return false }
        session?.stepAside()()
        // 附属卡的接收方正弹着确认框：写在工具栏里看不见，等选区回来又已经过时。
        guard let note, let session, !session.isAside else { return false }
        // 没选定时工具栏不在；正在交付时它要显示进度。这两种情形写在选区层上。
        guard let toolbar, !toolbar.isBusy, session.target != nil else { return session.notify(note) }
        toolbar.status = .notice(note)
        return true
    }
    func close() { session?.close() }

    // MARK: 一次选区

    private func use(_ session: any SelectionSession) async throws(ActionError) -> Outcome {
        let toolbar = ShotToolbar(retakes: Self.retakes) { [weak self] in self?.choose($0) }
        self.session = session; self.toolbar = toolbar; choice = .copy
        // 前者是组件开关，后者是选定位置：录屏这类只认位置的按钮要等选定才出现。
        let watches = [services.handoff?.changes, session.changes].compactMap { $0?.observe { [weak self] in self?.refresh() } }
        defer {
            watches.forEach { $0.cancel() }
            staleness?.cancel()
            session.close()
            self.session = nil; self.toolbar = nil
        }
        refresh()
        session.attach(toolbar)

        while true {
            let target = try await session.confirmed()
            let choice = choice
            self.choice = .copy
            if case .retake(let delay) = choice { return .retake(delay) }

            let words = Self.words(for: choice, in: toolbar.tools)
            staleness?.cancel()
            toolbar.status = nil
            isMissed = false
            toolbar.isBusy = true
            progress = Task {
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled { toolbar.status = .working(words.doing) }
            }
            let (result, end) = await deliver(choice, session, target)
            progress?.cancel()
            toolbar.isBusy = false
            toolbar.status = nil

            switch result {
            case .success(let content?): return .done(content)
            case .success(nil): continue   // 结果以附属卡留在选区里，或对方没有东西要给看
            case .failure(let error):
                if Task.isCancelled || !services.owner.isActive || end == .cancelled { throw .cancelled }
                // 期间锁屏或断屏，选区已经没了，没有地方再显示原因，交给宿主。
                if end != nil { throw error }
                // 选区还在：重试、换一个动作或重新选（CAP-03、CAP-04）。
                if let reason = Self.reason(error) {
                    explain(isMissed ? .failed(tr("没截到这个窗口"), again: .retake(.none)) : .failed(tr("\(words.failed)：\(reason)"), again: choice), about: target, session, toolbar)
                }
            }
        }
    }
    /// 原因只对出错的那个目标有效：窗口没了由选区服务提示重选，换了一扇就撤下。
    private func explain(_ failure: ShotToolbar.Status, about target: ScreenTarget, _ session: any SelectionSession, _ toolbar: ShotToolbar) {
        // 区域挪动或缩放仍是同一次选择。
        if case .region = target {
            if session.target != nil { toolbar.status = failure }
            return
        }
        guard session.target == target else { return }
        toolbar.status = failure
        // 同一块屏上改选另一扇窗口时选区服务不发 `changes`，只能自己看。
        staleness = Task {
            while session.target == target {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
            }
            toolbar.status = nil
        }
    }
    private func choose(_ new: Tool.Choice) {
        guard let session else { return }
        if new == .cancel { return session.close() }
        guard toolbar?.isBusy == false, session.target != nil else { return }
        // 换工具，卡随之撤掉；再点一次点亮的按钮就只是收起它。
        let shown = session.accessory
        session.dismissAccessory()
        if case .stay(let action, _) = new, action == shown { return }
        choice = new
        session.confirm()
    }

    // MARK: 交付

    /// 交付期间继续听选区的动静：按 Esc 要拦下还没写出去的内容；多按的回车作废，不能在失败后又触发一次复制。
    /// - Returns: `end` 是期间选区自行结束的原因，仍在时为 nil。
    private func deliver(_ choice: Tool.Choice, _ session: any SelectionSession, _ target: ScreenTarget) async -> (Result<Content?, ActionError>, end: ActionError?) {
        let work = Task { () -> Result<Content?, ActionError> in
            do throws(ActionError) { return .success(try await self.send(choice, session, target)) } catch { return .failure(error) }
        }
        let watch = Task { () -> ActionError? in
            while !Task.isCancelled {
                do throws(ActionError) { _ = try await session.confirmed() } catch {
                    if Task.isCancelled { return nil }
                    // 锁屏、断屏不拦：图已经在手里，用户可能正选着保存位置。
                    if error == .cancelled { work.cancel() }
                    return error
                }
            }
            return nil
        }
        let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        watch.cancel()
        return (result, await watch.value)
    }
    /// - Returns: nil 表示没有收场，选区留着。
    private func send(_ choice: Tool.Choice, _ session: any SelectionSession, _ target: ScreenTarget) async throws(ActionError) -> Content? {
        let handoff = services.handoff, version = session.version   // 先于取图：取图途中改选，交出去的就是过期的
        // 只交位置，不交像素（XFR-03）。返回即采集已开始；用户在预览里返回会抛错，选区随即回来。
        if case .live(let action) = choice {
            guard let handoff else { throw .notAccepted }
            return try await aside(session) { () async throws(ActionError) in
                try await handoff.perform(action, at: .selectionToolbar, input: .empty, version: nil, target: target)
            }
        }
        let image: ImageRef
        do throws(ActionError) { image = try await session.image() } catch {
            if case .window = target { isMissed = true }
            throw error
        }
        do throws(ActionError) {
            switch choice {
            case .save:
                guard let files = services.files else { throw .notAccepted }
                isChoosingPlace = true
                defer { isChoosingPlace = false }
                _ = try await aside(session) { () async throws(ActionError) in
                    try await files.save(image, suggestedName: Self.fileName()) { self.isChoosingPlace = false }
                }
            case .handoff(let action, let mayAsk):
                guard let handoff else { throw .notAccepted }
                // 位置只是摆放提示：编辑器在原位打开画布，贴图放在原处。
                let give = { () async throws(ActionError) in
                    try await handoff.perform(action, at: .selectionToolbar, input: .image(image), version: nil, target: target)
                }
                let result = mayAsk ? try await aside(session, give) : try await give()
                image.release()
                return result
            case .stay(let action, let asks):
                try await stay(action, asks: asks, image, version, session, target)
                image.release()
                return nil
            default: try await services.clipboard.write(.image(image))
            }
            // 走到这里的只有复制和保存；交给别的工具的在上面已经返回。
            handoff?.announceCaptured(image, from: services.owner, target: target)
            return .image(image)
        } catch { image.release(); throw error }
    }
    /// 交给结果留在选区里的动作。卡一挂上就算交接完，工具栏随即可用；对方的 `perform` 何时返回、之后成不成，由它的卡交代。
    private func stay(_ action: ActionID, asks: Bool, _ image: ImageRef, _ version: ContentVersion,
                      _ session: any SelectionSession, _ target: ScreenTarget) async throws(ActionError) {
        guard let handoff = services.handoff else { throw .notAccepted }
        let back = asks ? hide(session) : {}
        defer { back() }
        let (outcomes, out) = AsyncStream<Result<Void, ActionError>>.makeStream()
        let watch = session.changes.observe { if session.accessory == action { out.yield(.success(())) } }
        defer { watch.cancel() }
        let work = Task {
            do throws(ActionError) {
                try await handoff.perform(action, at: .selectionToolbar, input: .image(image), version: version, target: target).release()
                out.yield(.success(()))
            } catch { out.yield(.failure(error)) }
        }
        defer { work.cancel() }   // 只是不再等；路由不会因此取消对方
        for await outcome in outcomes { return try outcome.get() }
        throw .cancelled
    }
    /// 会弹出面板、询问或预览的操作：选区先让开，没成再回来；成了就由 `use` 收场。
    private func aside<Value>(_ session: any SelectionSession, _ body: () async throws(ActionError) -> Value) async throws(ActionError) -> Value {
        let back = hide(session)
        do { return try await body() } catch { back(); throw error }
    }
    private func hide(_ session: any SelectionSession) -> @MainActor () -> Void {
        // 从这里起是在等用户，不是在处理。进度不只是看不见，还会被旁白插播。
        progress?.cancel()
        toolbar?.status = nil
        return session.stepAside()
    }

    // MARK: 工具栏内容

    private static let retakes = SelectionOptions.Delay.allCases.filter { $0 != .none }.map {
        Tool(id: "retake\($0.rawValue)", title: tr("\($0.rawValue) 秒后重拍"), symbol: "timer", placement: .init(.more, 0), choice: .retake($0), caption: tr("\($0.rawValue) 秒"))
    }
    private func refresh() {
        guard let session, let toolbar else { return }
        // 目标没了，刚才点的按钮与原因也随之作废，不能算到下一个目标上。
        if session.target == nil { choice = .copy; toolbar.status = nil }

        var tools: [Tool] = []
        if services.files != nil { tools.append(Tool(id: "save", title: tr("保存…"), symbol: "square.and.arrow.down", placement: .init(.more, 10), choice: .save)) }
        let images = services.handoff?.actions(at: .selectionToolbar, for: .image, target: nil) ?? []
        // 留在选区里的，要弹窗时由对方经自己的卡让开；挂卡之前只有路由的授权说明会弹出来。
        tools += images.map { Tool($0, $0.staysInSelection ? .stay($0.id, asks: !$0.permissions.isEmpty) : .handoff($0.id, mayAsk: Self.mayAsk($0))) }
        if let target = session.target {
            let places = services.handoff?.actions(at: .selectionToolbar, for: .empty, target: target) ?? []
            tools += places.filter { place in !images.contains { $0.id == place.id } }.map { Tool($0, .live($0.id)) }
        }
        toolbar.lit = session.accessory?.rawValue
        // 编辑的两层次序号重叠，先看层。
        toolbar.tools = tools.sorted { ($0.placement.tier.rawValue, $0.placement.order, $0.id) < ($1.placement.tier.rawValue, $1.placement.order, $1.id) }
    }
    /// 对方可能先要授权、确认内容或选保存位置，那些窗口会被选区层压住。
    private static func mayAsk(_ action: ActionDescriptor) -> Bool {
        !action.permissions.isEmpty || !action.effects.isDisjoint(with: [.sendsNetwork, .writesFile])
    }
    static func fileName() -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")   // 不随系统历法变，文件名才能按时间排序
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return tr("截图 \(format.string(from: Date()))")
    }
    private static func words(for choice: Tool.Choice, in tools: [Tool]) -> (doing: String, failed: String) {
        switch choice {
        case .copy: (tr("正在复制"), tr("没有复制"))
        case .save: (tr("正在保存"), tr("没有保存"))
        default: (tr("正在处理"), tools.first { $0.choice == choice }.map { tr("没有完成「\($0.title.withoutEllipsis)」") } ?? tr("没有完成"))
        }
    }
    /// 取消是用户自己选的，不必说明。
    private static func reason(_ error: ActionError) -> String? {
        switch error {
        case .cancelled: nil
        case .disabled, .missing: tr("功能未开启")
        case .needsSetup(let what): what
        case .needsPermission: tr("缺少权限，在「\(Permission.settingsPath)」里允许")
        case .busy: tr("先结束正在进行的任务")
        case .notAccepted: tr("现在不能这样做")
        case .stale: tr("内容或目标变了")
        case .failed(_, let message): message
        }
    }
}
