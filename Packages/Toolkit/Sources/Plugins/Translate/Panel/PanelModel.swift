import Contracts
import Foundation
import Observation
import TranslateCommon
import Words

/// 一扇窗的全部状态。不碰窗口，所以选区里的译文卡也用它，换一个 `stage` 就能从卡片搬进窗口。
@MainActor @Observable package final class PanelModel {
    package struct Tools {
        let owner: Owner
        let directory: (any EngineDirectory)?, preference: (any RoutePreference)?
        let clipboard: (any Clipboard)?, handoff: (any ActionHandoff)?, reveal: (any Revealing)?
        /// 停止输入后自动翻译。到点时才问，设置里一改就算数。
        var isAutomatic: @MainActor () -> Bool = { true }
        var wait: @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    }
    /// 引擎停在待发送时怎么办。
    private enum Consent {
        /// 用户自己点的：往前走，要问就弹确认框。
        case ask
        /// 自动开始的：记住了确认才往前走，绝不弹框。
        case remembered
        /// 停在那里等用户。
        case hold
    }
    package enum MainButton { case translate, stop, copy }
    /// 双语贴图。按编号认：别的动作也收识别行，次序还可能在它前面。
    private static let pin: ActionID = "capture.pin.pin"
    /// OCR 的校对窗口。
    private static let review: ActionID = "ocr.text.review"

    package private(set) var text: String
    /// 原文来自几行识别结果，改过原文就不再标。
    package private(set) var recognized: Int?
    /// 原文框里选中的一段。有它就只翻这一段。
    package var selection: String?
    /// nil 是自动。
    package private(set) var from: LanguageID?
    package private(set) var detected: LanguageID?
    package private(set) var to: LanguageID
    package private(set) var phase = PanelPhase.idle
    package private(set) var routes: [RouteInfo] = []
    /// 这一扇窗用的路线，只管这一次（SVC-01）。用不了时仍是它，名称照样显示。
    package private(set) var route: RouteInfo
    /// 这份译文是谁译的就写谁的，不看眼下选着哪条路线。
    private var author: VendorCredit?
    /// 译文旁要写明的出处，没有译文时为 nil。
    package var credit: VendorCredit? { shown == nil ? nil : author }
    private var hasPin = false
    /// 贴图上写不下出处，非写不可的就不给钉。
    package var canPin: Bool { hasPin && credit?.mustStay != true }
    private var canReview = false
    /// 刚复制成功，按钮上写 1.5 秒「已复制」。
    package private(set) var hasCopied = false
    /// 复制、钉住没做成的原因，到下一次操作为止。
    package private(set) var trouble: String?
    /// 这次打开本来要带上选中的文字，没有辅助功能权限就没取：原文框下写一行。由组件定。
    package var lacksAccess = false

    /// 引擎弹窗、挂视图的地方。显示之前必须给。
    @ObservationIgnored package var stage: (any TranslationStage)?
    /// 「选一段」把键盘放回原文框。
    @ObservationIgnored package var focusSource: () -> Void = {}
    /// 把原文框连同撤销记录当场清空，不等界面下一次刷新。
    @ObservationIgnored package var eraseSource: () -> Void = {}
    /// 在浏览器里打开出处。
    @ObservationIgnored package var openLink: (URL) -> Void = { _ in }
    /// 那一行上的「开启…」。
    @ObservationIgnored package var requestAccess: () -> Void = {}
    /// 那一行上的「不再提示」。
    @ObservationIgnored package var hideAccessHint: () -> Void = {}

    @ObservationIgnored private let tools: Tools
    /// 改字、换语言、换路线都推进一版，旧的事件从此写不进来（XFR-05）。
    @ObservationIgnored private let source = ContentSource()
    /// 交来的识别行，评分与位置原样留着，校对要用。
    @ObservationIgnored private var lines: [TextLine] = []
    /// 原文出自的那张图。手输、选词、剪贴板来的没有。
    @ObservationIgnored private var origin: (version: ContentVersion, watch: Subscription?)?
    @ObservationIgnored private var run: (any TranslationRun)?
    @ObservationIgnored private var request: TranslationRequest?
    @ObservationIgnored private var hold: Hold?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// 只管这一次开始后的第一次待发送，用过即回到 `hold`。
    @ObservationIgnored private var consent = Consent.hold
    /// 等着停顿到点。
    @ObservationIgnored private var pause: Task<Void, Never>?
    /// 上一份译好或译到一半停下的，对应 `request`。改回原样时直接拿它，不重发。
    @ObservationIgnored private var kept: (phase: PanelPhase, detected: LanguageID?)?
    /// 原文是别的应用经系统服务或拖入带来的，用户还没改过。它在外接路线上不自动发送（CTL-08）。
    @ObservationIgnored private var isFromOutside: Bool
    /// 用户在这扇窗里自己选过路线。
    @ObservationIgnored private var isPicked = false
    @ObservationIgnored private var watches: [Subscription] = []
    @ObservationIgnored private var copied: Task<Void, Never>?
    @ObservationIgnored private var options: (route: TranslationRoute, lists: (from: [LanguageOption], to: [LanguageOption]))?

    /// - Parameters:
    ///   - version: OCR 这类跟着来源走的内容才有。
    ///   - isFromOutside: 别的应用带来的，外接路线一律等用户点「发送…」。
    ///   - target: 「译成」。
    package init(_ input: Content, following version: ContentVersion? = nil, isFromOutside: Bool = false, target: LanguageID, tools: Tools) {
        self.tools = tools; self.isFromOutside = isFromOutside
        to = target
        switch input {
        case .text(let text): self.text = text
        case .lines(let lines): text = lines.map(\.text).joined(separator: "\n"); recognized = lines.count; self.lines = lines
        default: text = ""
        }
        route = RouteInfo(id: .system, title: tr("系统翻译"), symbol: "display", isExternal: false)
        followPreference()
        watches = [tools.directory?.observe { [weak self] in self?.refresh() }, tools.preference?.changes.observe { [weak self] in self?.refresh() },
                   tools.handoff?.changes.observe { [weak self] in self?.refreshOffers() }].compactMap(\.self)
        refresh()
        refreshOffers()
        guard let version else { return }
        origin = (version, nil)
        let watch = version.onOutdated { [weak self] in self?.discard() }   // 开窗前就改过的，这一行里就已经清掉
        origin?.watch = watch
    }

    // MARK: 来源

    /// 图上可能刚遮住了什么，识别出的字、译文、在途请求与撤销记录一起作废（XFR-05）。用户在窗里改过的也清：里面可能还留着被遮住的那几个字。
    private func discard() {
        origin = nil   // 只作废这一次，之后用户自己输入的与那张图无关
        eraseSource()
        invalidate()
        request = nil; kept = nil
        text = ""; recognized = nil; lines = []; selection = nil; detected = nil
        phase = .outdated
    }
    /// 图在别的线程改时通知可能还没排到，所以写入、送出、复制、钉住之前各看一次。
    private func checkOrigin() -> Bool {
        guard origin?.version.isOutdated == true else { return true }
        discard()
        return false
    }

    // MARK: 路线

    /// 用首选的那条；它不在就停在「走不了」，不自己换一条。
    private func followPreference() {
        routes = tools.directory?.routes ?? []
        let wanted = tools.preference?.preferred ?? .builtIn
        let found = routes.first { if case .service(let id) = wanted { $0.id.service == id } else { $0.id == .system } }
        if let found { route = found; return }
        switch wanted {
        case .builtIn: route = RouteInfo(id: .system, title: engine(of: .system)?.title ?? tr("系统翻译"), symbol: "display", isExternal: false)
        case .service(route.id.service): break   // 刚才还在，知道它属于哪个引擎，原因能说得更准
        case .service(let id): route = RouteInfo(id: TranslationRoute(engine: "", service: id), title: tools.preference?.title ?? "", symbol: "server.rack", isExternal: true)
        }
    }
    private func engine(of route: TranslationRoute) -> EngineInfo? { tools.directory?.engines.first { $0.id == route.engine } }
    private var block: PanelBlock? {
        let engines = tools.directory?.engines ?? []
        guard let on = engines.first(where: \.isOn) else { return .allOff }
        if let info = routes.first(where: { $0.id == route.id }) { return info.state == .systemOnly ? .systemOnly : nil }
        if let engine = engine(of: route.id), !engine.isOn { return .closed(engine: engine.title) }
        if routes.isEmpty { return .noService(engine: on.title) }
        return isPicked ? .gone(service: route.title) : .preferredMissing
    }
    /// 引擎开关、服务配置、首选变了。没有东西在译也没有译文时跟着首选走，其余时候换路线只由用户自己来。
    private func refresh() {
        let isFree = switch phase {
        case .blocked(.systemOnly): false   // 这时首选会显示成系统自带，一次切换又不止通知一回：跟着走就把刚写上的原因冲掉了
        case .idle, .outdated, .blocked: true
        default: false
        }
        if isFree, !isPicked { followPreference() }
        settle()
    }
    /// 路线的名称、状态以目录为准；走不了就停下写明原因。
    private func settle() {
        routes = tools.directory?.routes ?? []
        if let info = routes.first(where: { $0.id == route.id }) { route = info }
        switch (phase, block) {
        case (.blocked, nil): phase = .idle   // 限制解除后不替用户重来（SVC-06）
        // 已经显示出来的译文是独立的一份，引擎关了也留着。
        case (.done, _), (.unfinished, _), (.stale, _), (.outdated, _), (_, nil): break
        case (_, let block?):
            stopRun()
            phase = .blocked(block)
        }
    }
    package var canUseSystem: Bool { routes.contains { !$0.isExternal && $0.state == .ready } }
    package var canReveal: Bool { tools.reveal != nil }
    package var notice: PanelNotice? {
        guard var notice = PanelCopy.notice(for: phase, route: route, canUseSystem: canUseSystem) else { return nil }
        if !canReveal { notice.buttons.removeAll(where: \.needsReveal) }
        return notice
    }

    // MARK: 输入

    private var input: String { selection.flatMap { Segments.split($0).isEmpty ? nil : $0 } ?? text }
    package var hasInput: Bool { !Segments.split(text).isEmpty }

    package func edit(_ new: String) {
        guard new != text else { return }
        switch phase { case .done, .unfinished: kept = (phase, detected); default: break }
        text = new
        recognized = nil; detected = nil
        isFromOutside = false
        let old = shown, wasOutdated = phase == .outdated
        invalidate()
        if case .blocked = phase { return }
        phase = old.flatMap { hasInput ? .stale($0) : nil } ?? .idle
        if wasOutdated { settle() }   // 这段时间引擎可能关了，一直没有写出来
        startAfterPause()
    }
    /// 停下来才开始。再改字、或用户自己先动了手，`stopRun` 会作废这一次。
    private func startAfterPause() {
        guard isRestartable, hasInput else { return }
        pause = Task { [weak self, wait = tools.wait, length = route.isExternal ? Duration.seconds(1) : .milliseconds(500)] in
            await wait(length)
            if !Task.isCancelled { self?.pauseEnded() }
        }
    }
    private var isRestartable: Bool { switch phase { case .idle, .stale: true; default: false } }
    private func pauseEnded() {
        pause = nil
        guard checkOrigin(), isRestartable, hasInput, block == nil, tools.isAutomatic() else { return }
        if let kept, request == makeRequest() { (phase, detected) = kept } else { start(.remembered) }
    }
    /// 译文框里正显示着的字。
    package var shown: String? {
        switch phase {
        case .done(let output): output.text
        case .running(_, let partial): partial
        case .unfinished(let text), .stale(let text): text
        case .idle, .waiting, .outdated, .failed, .blocked: nil
        }
    }
    package func setSource(_ language: LanguageID?) {
        guard language != from else { return }
        reconfigure { from = language; detected = nil }
    }
    package func setTarget(_ language: LanguageID) {
        guard language != to else { return }
        reconfigure { to = language }
    }
    package func setRoute(_ info: RouteInfo) {
        guard info.id != route.id else { return }
        isPicked = true
        reconfigure { route = info }
    }
    /// 「自动」而还没认出语言时没有东西可换。
    package var canSwap: Bool { from != nil || detected != nil }
    /// 互换语向；有译文时它就成了新的原文。
    package func swap() {
        guard let source = from ?? detected else { return }
        reconfigure {
            (from, to) = (to, source)
            detected = nil
            if case .done(let output) = phase { text = output.text; recognized = nil; selection = nil }
        }
    }
    /// 翻过或正在翻就按新的重来；外接又没记住确认的停在待发送。
    private func reconfigure(_ change: () -> Void) {
        let wasIdle = phase == .idle || phase == .outdated, wasPausing = pause != nil
        change()
        invalidate()
        if !wasIdle { return start(automatic) }
        settle()
        if wasPausing { startAfterPause() }   // 刚打的字还没译，不能因为换了语言就不译了
    }
    private func invalidate() { stopRun(); trouble = nil; hasCopied = false }

    // MARK: 翻译

    /// 不是用户点出来的那些开始。
    private var automatic: Consent { isFromOutside ? .hold : .remembered }
    /// 窗口就绪后调一次：带着原文来的当场开始，外接又没记住确认的停在待发送。
    package func begin() { if hasInput { start(automatic) } }
    /// 按钮「翻译」「重试…」与 ⌘⏎。外接的直接弹确认框，旧确认不复用（SVC-05）。
    package func translate() {
        if case .running = phase { return }
        if case .waiting(.confirm) = phase { proceed() } else { start(.ask) }
    }
    /// 「发送…」「下载…」。等着的这段时间里用户可能又选了别的一段，要发的始终是眼前选着的。
    package func proceed() {
        guard checkOrigin(), case .waiting(let waiting) = phase, let run, let request else { return }
        if waiting == .confirm, Segments.split(input) != request.segments { start(.ask) } else { run.proceed() }
    }
    /// 「停止」「取消」。收到的字留下；还一个字都没有时，外接的回到待发送。
    package func stop() {
        guard case .running(_, let partial) = phase else { return }
        invalidate()
        if let partial { phase = .unfinished(partial) } else if route.isExternal { start(.hold) } else { phase = .idle }
    }

    private func makeRequest() -> TranslationRequest { TranslationRequest(segments: Segments.split(input), from: from, to: to, route: route.id) }
    private func start(_ consent: Consent) {
        guard checkOrigin(), phase != .outdated else { return }
        invalidate()
        phase = .idle; kept = nil
        settle()
        guard phase == .idle, let stage, hasInput, let directory = tools.directory else { return }
        let engine: any TranslationEngine
        do throws(ActionError) { engine = try directory.engine(for: route.id) } catch { phase = .failed(.engineClosed); return }
        self.consent = consent
        let request = makeRequest(), version = source.current
        phase = .running(nil, partial: nil)
        author = route.credit
        let run = engine.start(request, on: stage)
        self.run = run; self.request = request
        hold = tools.owner.ledger.hold(label: tr(key: .init("translate.task", defaultValue: "翻译", comment: "正在译的这件事，名词：停不下来时写在「仍占用：」后面")), for: tools.owner)
        task = Task { [weak self, events = run.events] in
            for await event in events {
                guard let self, version.isCurrent, checkOrigin() else { return }
                receive(event)
            }
        }
    }
    private func receive(_ event: TranslationEvent) {
        let partial = if case .running(_, let partial) = phase { partial } else { String?.none }
        switch event {
        case .detected(let language): detected = language
        case .waiting(.confirm) where consent == .ask: consent = .hold; run?.proceed()
        case .waiting(.confirm) where consent == .remembered && route.skipsConfirm: consent = .hold; run?.proceed(mayAsk: false)   // 放不行会再停一次
        case .waiting(let waiting): phase = .waiting(waiting)
        case .working(let working): phase = .running(working, partial: partial)
        case .partial(let text): phase = .running(.receiving, partial: text)
        case .finished(let output):
            detected = output.from
            end(as: .done(output))
        case .failed(.cancelled): end(as: partial.map(PanelPhase.unfinished) ?? .idle)
        case .failed(let failure): end(as: failure.keepsPartial ? partial.map(PanelPhase.unfinished) ?? .failed(failure) : .failed(failure))
        }
    }
    private func end(as phase: PanelPhase) {
        run = nil; hold?.release(); hold = nil
        self.phase = phase
        settle()   // 引擎关了、限制开了，原因以目录说的为准
    }
    private func stopRun() {
        source.advance()
        pause?.cancel(); pause = nil
        task?.cancel()
        run?.cancel(); run = nil
        hold?.release(); hold = nil
    }

    // MARK: 结果

    package var main: MainButton {
        switch phase {
        case .idle, .stale, .outdated: .translate
        case .running: .stop
        case .waiting, .done, .unfinished, .failed, .blocked: .copy
        }
    }
    package var canUseMain: Bool {
        switch main {
        case .translate: hasInput
        case .stop: true
        case .copy: copyable != nil
        }
    }
    /// 过期的译文不给复制。
    private var copyable: String? {
        switch phase {
        case .done(let output): output.text
        case .unfinished(let text): text
        default: nil
        }
    }
    package func pressMain() { switch main { case .translate: translate(); case .stop: stop(); case .copy: copy() } }

    /// 译好的，逐段对得上时一段一行，否则整块一行，不伪造对应关系。
    package var pairs: [TextLine] {
        guard case .done(let output) = phase, let request else { return [] }
        guard let parts = output.segments, parts.count == request.segments.count else { return [TextLine(request.segments.joined(separator: "\n"), translation: output.text)] }
        return zip(request.segments, parts).map { TextLine($0, translation: $1) }
    }
    /// 只写译文。返回的任务说写成没有；没有可写的为 nil。
    @discardableResult package func copy() -> Task<Bool, Never>? {
        guard checkOrigin(), let text = copyable, let clipboard = tools.clipboard else { return nil }
        trouble = nil
        let version = source.current
        return Task { [weak self] in
            let failure: ActionError?
            do throws(ActionError) { try await clipboard.write(.text(text)); failure = nil } catch { failure = error }
            guard let self, version.isCurrent else { return failure == nil }
            if let failure { trouble = PanelCopy.reason(failure, or: tr(key: .init("translate.copyFailed", defaultValue: "没有复制", comment: "译文下面的一句原因，不是标题"))); return false }
            hasCopied = true
            copied?.cancel()
            copied = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { self?.hasCopied = false }
            }
            return true
        }
    }
    private func refreshOffers() {
        let offers = Set((tools.handoff?.actions(at: .resultPanel, for: .lines, target: nil) ?? []).map(\.id))
        // 任何会话的动静都会通知到这里，没变就不刷新界面。
        if hasPin != offers.contains(Self.pin) { hasPin.toggle() }
        if canReview != offers.contains(Self.review) { canReview.toggle() }
    }
    /// 贴出去的是独立的一份。
    @discardableResult package func pin() -> Task<Bool, Never>? {
        let lines = pairs
        return checkOrigin() && canPin && !lines.isEmpty ? hand(lines, to: Self.pin, or: tr(key: .init("translate.pinFailed", defaultValue: "没有钉住", comment: "译文下面的一句原因，不是标题"))) : nil
    }
    /// 有拿不准的行，又开着 OCR 的校对窗口。没有评分的也算拿不准；改过原文就不是那几行了。
    package var needsReview: Bool { recognized != nil && canReview && lines.contains { ($0.confidence ?? 0) < 0.9 } }
    /// 校对窗口拿到的是独立的一份，改了也不影响这里。
    package func review() -> Task<Bool, Never>? { checkOrigin() && needsReview ? hand(lines, to: Self.review, or: tr("没有打开校对")) : nil }
    private func hand(_ lines: [TextLine], to action: ActionID, or other: String) -> Task<Bool, Never>? {
        guard let handoff = tools.handoff else { return nil }
        trouble = nil
        let version = source.current
        return Task { [weak self] in
            do throws(ActionError) { try await handoff.perform(action, at: .resultPanel, input: .lines(lines), version: nil, target: nil).release(); return true } catch {
                if let self, version.isCurrent, error != .cancelled { trouble = PanelCopy.reason(error, or: other) }
                return false
            }
        }
    }

    // MARK: 菜单与按钮

    /// 用到时才查，同一条路线只查一次。没有引擎可问时给固定的表。
    package func languages() async -> (from: [LanguageOption], to: [LanguageOption]) {
        if let options, options.route == route.id { return options.lists }
        let route = route.id
        guard let engine = try? tools.directory?.engine(for: route) else {
            let all = Languages.sorted(Languages.all).map { LanguageOption(id: $0) }
            return (all, all)
        }
        let lists = await engine.languages(for: route)
        options = (route, lists)
        return lists
    }
    /// 弹菜单的几个按钮（换服务、选择语言）由视图自己接。
    package func press(_ button: PanelNotice.Button) {
        switch button {
        case .download, .send: proceed()
        case .cancel: stop()
        case .retry, .translate: translate()
        case .copy: copy()
        case .pickPart: focusSource()
        case .useSystem: if let system = routes.first(where: { !$0.isExternal }) { setRoute(system) }
        case .editKey, .editSecret, .setUp: openServices()
        case .openFeature: tools.reveal?.reveal(tools.directory?.engines.first.map { .component($0.id) } ?? .feature("translate"))
        case .changeService, .pickSource, .pickTarget: break
        }
    }
    package func openCredit() { if let link = credit?.link { openLink(link) } }
    package func openServices() { tools.reveal?.reveal(.services(purpose: "translate")) }

    // MARK: 收场

    /// 关窗、选区结束、停用。可重复调用；返回的任务结束即再没有东西在跑。
    @discardableResult package func close() -> Task<Void, Never>? {
        source.close()
        origin = nil
        stopRun()
        watches = []; copied?.cancel()
        stage = nil
        return task
    }
}
extension TranslationFailure {
    /// 普通断流留下已收到的字；限制生效、引擎关闭、回复不合规矩时不留。
    fileprivate var keepsPartial: Bool {
        switch self {
        case .offline, .unreachable, .server, .timeout, .interrupted: true
        default: false
        }
    }
}
