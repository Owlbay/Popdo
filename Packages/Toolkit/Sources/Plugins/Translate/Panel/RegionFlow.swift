import AppKit
import Contracts
import Selection
import TranslateCommon

/// 让旁白读出来。测试换成只记录的。
@MainActor struct RegionVoice {
    /// 卡看得见吗。还没挂上、选区让开时都看不见。
    var isSeen: @MainActor (NSView) -> Bool = { $0.window?.isVisible == true }
    var announce: @MainActor (String) -> Void = {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: $0, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

/// 挂在选区里的一次翻译，从识别行到复制、钉住、转进窗口或撤掉。截图的选区与自己开的共用，差别都在 `RegionMount` 里。
@MainActor final class RegionTranslation {
    let model: PanelModel
    private(set) var card: RegionCard!
    private(set) var isEnded = false
    private let mount: any RegionMount, stage: RegionStage, voice: RegionVoice
    private let toWindow: @MainActor (PanelModel) -> any PanelSurface, retire: @MainActor (PanelModel) -> Void
    /// 复制、钉住、校对正在办，连按不重来。
    private var isWorking = false
    /// 上一次念出来的话。
    private var spoken: String?

    /// - Parameters:
    ///   - toWindow: 同一个模型换到一扇窗里接着走。
    ///   - retire: 用不着了，收掉模型。
    init(_ model: PanelModel, on mount: any RegionMount, voice: RegionVoice, toWindow: @escaping @MainActor (PanelModel) -> any PanelSurface, retire: @escaping @MainActor (PanelModel) -> Void) {
        self.model = model; self.mount = mount; self.voice = voice; self.toWindow = toWindow; self.retire = retire
        stage = RegionStage(mount)
        card = RegionCard(model) { [weak self] in self?.act($0) }
        stage.card = card
        stage.onReturn = { [weak self] in self?.spoken = nil; self?.speak() }   // 回来时要说清现在怎样，哪怕还是同一句
        model.stage = stage
    }
    /// 先挂上再开始：系统翻译要借卡所在的窗口，挂不上也就一个字都不译。
    func begin() throws(ActionError) {
        try mount.attach(card) { [weak self] in self?.press() }
        model.begin()
        follow(self) { $0.update() }
    }
    private func update() {
        if isEnded { return }
        card.update()
        speak()
    }
    private func speak() {
        guard !isEnded, let text = card.spoken else { return }
        guard text != spoken, voice.isSeen(card) else { return }
        spoken = text
        voice.announce(text)
    }

    // MARK: 用户做的

    /// 回车，与点强调色的那个按钮一样。
    func press() { if !isEnded { card.main?.press() } }
    private func act(_ act: RegionCard.Act) {
        if isEnded || isWorking { return }
        switch act {
        case .copy, .notice(.copy): finish(model.copy())
        case .pin: finish(model.pin())
        case .review:
            // 校对窗口要拿键盘，选区先让开。
            let back = stage.stepAside()
            finish(model.review(), otherwise: back)
        case .open: move()
        case .settings: move(); model.openServices()
        case .credit: move(); model.openCredit()   // 浏览器也会被选区层压住
        // 下面几样都要在别的窗里接着做，那些窗会被选区层压住。
        case .notice(let button) where [.download, .editKey, .setUp, .openFeature, .pickPart].contains(button): move(); model.press(button)
        case .notice(let button): model.press(button)
        }
    }
    /// 做成了就收起选区；没做成的原因在卡上，可以再试。
    private func finish(_ work: Task<Bool, Never>?, otherwise back: @escaping @MainActor () -> Void = {}) {
        guard let work else { return back() }
        isWorking = true
        Task {
            let isDone = await work.value
            isWorking = false
            if isEnded { return }
            guard isDone else { return back() }
            end()
            mount.closeSelection()
        }
    }
    private func move() {
        isEnded = true
        mount.closeSelection()   // 先收选区，它盖着一切
        let window = toWindow(model)
        stage.moved = window; model.stage = window
        // 系统翻译借的是卡里的视图，随选区一起没了，在窗口里重来一次。已经发出去的外接请求不靠窗口，接着收。
        if case .running = model.phase, !model.route.isExternal { model.stop(); model.begin() }
    }

    // MARK: 收场

    /// 停下在途的翻译。卡由选区那边撤。
    func end() {
        if isEnded { return }
        isEnded = true
        retire(model)
    }
}

/// 「截图翻译」：框选，松手就认字并翻译，译文卡留在选区下方。重新框选就换成新的那一块，直到复制、钉住、转进窗口或取消。
@MainActor final class RegionFlow {
    private let selection: any SelectionService, voice: RegionVoice
    private let read: @MainActor (ImageRef, ContentVersion) async throws(ActionError) -> [TextLine]
    private let make: @MainActor ([TextLine], ContentVersion, any RegionMount) -> RegionTranslation
    private var session: (any SelectionSession)?
    private(set) var translation: RegionTranslation?
    /// 正在处理的是哪一版，以及它变了没有。
    private var version: ContentVersion?, watch: Subscription?, reading: Task<Void, Never>?
    /// 自己收起选区时的结果；没有就是用户取消。
    private var outcome: Result<Void, ActionError>?
    /// 最近一下是鼠标。
    var isClick = false

    init(_ selection: any SelectionService, voice: RegionVoice, read: @escaping @MainActor (ImageRef, ContentVersion) async throws(ActionError) -> [TextLine],
         make: @escaping @MainActor ([TextLine], ContentVersion, any RegionMount) -> RegionTranslation) {
        self.selection = selection; self.voice = voice; self.read = read; self.make = make
    }

    /// 又触发了一次：把选区带回最前。让开着时不会因此回来，那是用户正看着确认框。
    func reveal() { session?.stepAside()() }

    /// 返回即做完；取消抛 `.cancelled`。两种情形屏幕上都不留选区。
    func run() async throws(ActionError) {
        let session = try await selection.begin(SelectionOptions(mode: .region, confirmsOnRelease: true))
        self.session = session
        // 在框里点一下，选区服务也当成确认。那不是「复制译文」，只有回车才算。
        let clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp, .keyDown]) { [weak self] in self?.isClick = $0.type == .leftMouseUp; return $0 }
        let error = await listen(to: session)
        clicks.map(NSEvent.removeMonitor)
        session.close()
        self.session = nil
        drop()
        await reading?.value
        if let outcome { return try outcome.get() }
        throw error
    }
    private func listen(to session: any SelectionSession) async -> ActionError {
        while true {
            do throws(ActionError) { _ = try await session.confirmed() } catch { return error }
            if version?.isCurrent == true { if !isClick { translation?.press() } } else { start(session) }
        }
    }
    private func drop() {
        watch = nil; version = nil
        reading?.cancel()
        translation?.end(); translation = nil
    }
    private func start(_ session: any SelectionSession) {
        drop()
        let version = session.version   // 先于取图：取图途中挪了框，这张就是过期的
        self.version = version
        // 用方向键挪了框：旧译文当场撤掉，等用户按回车再认新的。
        watch = version.onOutdated { [weak self, weak session] in
            guard let self, let session else { return }
            drop()
            show(PanelNotice(lead: .none, text: "图片改过了", buttons: [.cancel, .translate]), in: session)
        }
        show(PanelNotice(lead: .busy, text: "识别中", buttons: [.cancel]), in: session)
        reading = Task { [reading] in
            await reading?.value   // 上一块取消后马上就停，等它放掉图
            do throws(ActionError) {
                let lines = try await read(try await session.image(), version)
                if Task.isCancelled || !version.isCurrent { return }
                if lines.isEmpty { return show(PanelNotice(lead: .none, text: "没有文字", buttons: [.cancel]), in: session) }
                let translation = make(lines, version, SessionMount(session) { [weak self] in self?.outcome = .success(()); session.close() })
                self.translation = translation
                try translation.begin()
            } catch {
                if Task.isCancelled || !version.isCurrent { return }
                // 识字没成：收起选区，由宿主说明原因。
                outcome = .failure(error)
                session.close()
            }
        }
    }
    private func show(_ notice: PanelNotice, in session: any SelectionSession) {
        let bar = RegionBar(notice) { if $0 == .translate { session.confirm() } else { session.close() } }
        session.attach(bar)
        // 重新框选的一瞬间会接连换几条，只念留下来的那条。
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            if voice.isSeen(bar) { voice.announce(notice.text) }
        }
    }
}
