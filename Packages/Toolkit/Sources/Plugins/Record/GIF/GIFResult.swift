import AppKit
import Contracts
import Look
import RecordCommon
import Words

/// 动图窗：看一段视频，选取哪一段、多大、每秒几帧、循环不循环，存成动图。
@MainActor final class GIFResult: ResultCommands {
    /// 正式的窗口；测试换成不显示的。
    static var makeWindow: @MainActor (ResultView, any ResultCommands) -> any ResultPresenting = { ResultWindow($0, title: tr("动图"), commands: $1) }

    /// 片段是自己的一份，关窗时删；用户自己的文件没有这个，从不动它。
    struct Kept { let id: UUID, bytes: Int64, library: ClipLibrary }
    /// 导出走到哪一步。
    enum Export: Equatable { case none, choosing, waiting, writing(Double) }

    let video: VideoFile, source: ContentSource
    private(set) var savedURL: URL?
    /// 结尾缺了什么：不能让人以为录全了（VID-07）。
    var gap: String?
    private(set) var export = Export.none { didSet { if export != oldValue { arrange() } } }
    private(set) var range: Range<Duration>
    private(set) var options: GIFOptions
    private var closing: Task<Void, Never>?
    var isClosed: Bool { closing != nil }
    /// 用户自己的文件关掉窗什么也不丢，不算没保存。
    var isUnsaved: Bool { kept != nil && savedURL == nil && !isClosed }
    private let kept: Kept?, startedAt: Date, owner: Owner, files: any FileAccess, prompts: any Prompts, workload: any Workload, onChoose: (GIFOptions) -> Void, onClose: (GIFResult) -> Void
    private(set) var view: ResultView?, window: (any ResultPresenting)?, player: ClipPlayer?, panel: GIFPanel?, foot: GIFFoot?
    private var hold: Hold?, saving: Task<Result<Void, ActionError>, Never>?, isFailed = false
    /// 正开着的询问；同时只有一个。
    private var asking: Task<Void, Never>?
    private var guessing: Task<Void, Never>?, sampling: Task<Void, Never>?
    /// 估出来的大小，还没有时为 nil。
    private var guess: Int64?
    /// 用户按了播放，还没按停。到终点从头来时播放器会停一下，不能看它。
    private var isRolling = false

    init(_ video: VideoFile, _ kept: Kept?, startedAt: Date, _ source: ContentSource, _ options: GIFOptions, _ owner: Owner, files: any FileAccess, prompts: any Prompts, workload: any Workload,
         onChoose: @escaping (GIFOptions) -> Void, onClose: @escaping (GIFResult) -> Void) {
        self.video = video; self.kept = kept; self.startedAt = startedAt; self.source = source; self.options = options; self.owner = owner; self.files = files; self.prompts = prompts; self.workload = workload
        self.onChoose = onChoose; self.onClose = onClose
        range = .zero..<min(video.duration, GIFExport.longest)
        if let kept { hold = owner.ledger.hold(label: tr("未保存的录制"), bytes: Int(kept.bytes), for: owner) }
    }

    // MARK: 窗口

    /// - Parameter isFull: 录到上限自己停的，说一声。
    func show(isFull: Bool = false) {
        guard !isClosed else { return }
        if window == nil {
            let player = ClipPlayer(video.file, duration: video.duration), panel = GIFPanel(video) { [weak self] in self?.choose($0) }
            let foot = GIFFoot(video.duration, toggle: { [weak self] in self?.togglePlay() }, onChange: { [weak self] in self?.cut($0) }, onSeek: { [weak self] in self?.seek($0) })
            let view = ResultView(title: kept == nil ? video.file.url.lastPathComponent : tr("动图"), detail: kept == nil ? video.duration.clockText : "", stage: PlayerView(player.player),
                                  ratio: CGFloat(video.width) / CGFloat(video.height), widest: kept == nil ? 560 : 620, side: panel, foot: foot, footHeight: GIFFoot.height)
            player.isMuted = true
            player.onChange = { [weak self] in self?.played() }
            self.player = player; self.panel = panel; self.foot = foot; self.view = view
            panel.options = options
            foot.trim.range = range
            arrange(); played(); estimate(); sample()
            if let gap { view.toast = .init(.warning, gap) }
            window = Self.makeWindow(view, self)
        }
        if isFull, gap == nil { view?.toast = .init(.symbol("timer", .quiet), tr("到 30 秒，自动停止")) }
        window?.show()
    }
    private func arrange() {
        guard let view, !isClosed else { return }
        let isBusy = export != .none
        switch export {
        case .none, .choosing:
            let save = FloatingBarButton(isFailed ? tr("重试") : tr("保存…"), height: 32) { [weak self] in self?.save() }
            save.isEnabled = export == .none
            view.buttons = (kept != nil && savedURL == nil ? [FloatingBarButton(tr("放弃"), symbol: "trash") { [weak self] in self?.askDiscard() }] : []) + [save]
        case .waiting, .writing:
            // 只是百分比变了就不重建，免得「取消」丢了键盘焦点。
            let progress = view.buttons.first as? GIFProgress ?? GIFProgress()
            progress.part = if case .writing(let part) = export { part } else { nil }
            if view.buttons.first !== progress { view.buttons = [progress, FloatingBarButton(tr("取消"), isPrimary: false, height: 32) { [weak self] in self?.saving?.cancel() }] } else { view.needsLayout = true }
        }
        panel?.isEnabled = !isBusy; foot?.isEnabled = !isBusy
    }

    // MARK: 播放

    func togglePlay() {
        guard export == .none, let player else { return }
        if isRolling { isRolling = false; player.pause(); return }
        if player.position < range.lowerBound || player.position >= range.upperBound - .milliseconds(50) { player.seek(to: range.lowerBound) }
        isRolling = true
        player.play()
        played()
    }
    private func pause() { isRolling = false; player?.pause(); played() }
    /// 只放选中的一段，导出来是什么样就怎么放。
    private func played() {
        guard let player else { return }
        if isRolling, player.position >= range.upperBound {
            if options.loops { player.seek(to: range.lowerBound); player.play() } else { isRolling = false; player.pause() }
        }
        foot?.isPlaying = isRolling
        foot?.trim.playhead = player.position
    }
    private func seek(_ time: Duration) { isRolling = false; player?.pause(); player?.seek(to: time) }

    // MARK: 选

    /// 拖一头时看着那一头的画面。
    private func cut(_ range: Range<Duration>) {
        let isStart = range.lowerBound != self.range.lowerBound && range.upperBound <= self.range.upperBound   // 拖过 30 秒时另一头跟着走
        self.range = range
        seek(isStart ? range.lowerBound : max(range.lowerBound, range.upperBound - .milliseconds(50)))   // 终点那一刻已经不在里面
        foot?.show(range)
        estimate()
    }
    private func choose(_ options: GIFOptions) {
        guard options != self.options else { return }
        self.options = options
        onChoose(options)
        estimate()
    }
    /// 停手一小会儿再估；估出来之前宁可空着，也不留一个已经不对的数。
    private func estimate() {
        let last = guessing, export = GIFExport(video, range, options)
        last?.cancel()
        guess = nil
        panel?.size = ""
        guessing = Task { [weak self, owner] in
            await last?.value   // 前一次要解完手上那帧才停；排着来，关窗时等最后一个就够了
            guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
            try? await owner.run(tr("预估动图大小"), work: { try await export.estimate() }) { bytes in
                if let self, !Task.isCancelled { self.guess = bytes; self.panel?.size = tr("约 \(Words.size(bytes))") }
            }
        }
    }
    /// 取段条上的画面。
    private func sample() {
        let count = max(4, min(16, Int((720 / (42 * Double(video.width) / Double(video.height))).rounded()))), video = video
        sampling = Task { [weak self, owner] in
            try? await owner.run(tr("读视频画面"), work: {
                let stills = video.stills(longEdge: 240)
                var frames: [CGImage] = []
                for index in 0..<count {
                    try Task.checkCancellation()
                    frames.append(try await stills.image(at: video.duration * (Double(index) + 0.5) / Double(count)))
                }
                return frames
            }) { self?.foot?.trim.frames = $0 }
        }
    }

    // MARK: 导出

    func save() { Task { try? await saveNow() } }   // 失败写在窗里
    /// 已经在导出就等那一次。取消抛 `.cancelled`，片段不变。
    func saveNow() async throws(ActionError) {
        if isClosed { throw .stale }
        if let saving { return try await saving.value.get() }
        show()
        pause()
        let work = GIFExport(video, range, options), task = Task { await write(work) }
        saving = task
        export = .choosing
        let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        saving = nil
        export = .none
        try result.get()
    }
    private func write(_ work: GIFExport) async -> Result<Void, ActionError> {
        let bytes = guess ?? 0
        do throws(ActionError) {
            let workload = workload
            let file = try await files.save(suggestedName: name, type: "com.compuserve.gif", onChosen: { [weak self] in self?.view?.toast = nil; self?.export = .writing(0) }) { [weak self] place in
                do {
                    let job = try await MainActor.run { try workload.begin(tr("正在导出动图"), .foreground) }
                    defer { job.finish() }
                    // 一次只导一个；轮不到就说清楚在等什么。
                    var slot = try job.offer(.gifExport, bytes: work.workingBytes)
                    if slot == nil {
                        await MainActor.run { self?.export = .waiting }
                        slot = try await job.take(.gifExport, bytes: work.workingBytes)
                        await MainActor.run { self?.export = .writing(0) }
                    }
                    defer { slot?.release() }
                    try await workload.ensureSpace(bytes, at: place.deletingLastPathComponent())
                    try await work.write(to: place) { part in Task { @MainActor in self?.advance(to: part) } }
                } catch { throw GIFExport.explain(error) }
            }
            savedURL = file.url; isFailed = false
            hold?.release(); hold = nil
            guessing?.cancel()
            if let bytes = (try? FileManager.default.attributesOfItem(atPath: file.url.path))?[.size] as? NSNumber { panel?.size = Words.size(bytes.int64Value) }
            view?.toast = .init(.done, tr("已保存"), buttons: [.init(tr("在访达中显示"), isPrimary: false) { [files] in files.reveal([file.url]) }])
            return .success(())
        } catch {
            if case .failed(let code, let text) = error {
                isFailed = true
                // 文件出错的原因本身就是「没存成」，英文不再说一遍。
                let title = code == .file ? String(format: tr(key: .init("save.failed.file", defaultValue: "没有保存：%1$@", comment: "占位是原因，如「存不到这里，换个文件夹」；英文的原因自己就是整句，只写它")), text) : tr("没有保存：\(text)")
                view?.toast = .init(.failure, title, buttons: [.init(tr("换个位置…"), isPrimary: false) { [weak self] in self?.save() }])
            }
            return .failure(error)
        }
    }
    /// 迟到的不算。
    private func advance(to part: Double) { if case .writing(let old) = export, part > old { export = .writing(part) } }
    /// 「动图 12-24 09.41.gif」，前两个字跟界面语言。冒号在访达里不能用。
    var name: String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "MM-dd HH.mm"
        return tr("动图 \(format.string(from: startedAt)).gif")
    }

    // MARK: 问

    /// 自己停下的：先说清为什么停、保住了多少。
    func tell(_ ended: Ended) {
        let isFull = if case .writer(.diskFull, _) = ended { true } else { false }
        ask(Question(title: ended.title, detail: ended.detail, icon: .recordFailure, buttons: [.init(id: "discard", title: tr("放弃"), role: .destructive), .init(id: "open", title: isFull ? tr("换个位置…") : tr("查看"), role: .primary, isEscape: true)])) { [weak self] in
            if $0 == "discard" { await self?.discard(); return }
            self?.show()
            if isFull { self?.save() }
        }
    }
    private func askDiscard() {
        ask(Question(title: tr("放弃这段录制？"), detail: tr("已录 \(video.duration.clockText)，放弃后无法找回。"), buttons: [.init(id: "discard", title: tr("放弃"), role: .destructive), .init(id: "cancel", title: tr("取消"), role: .cancel)])) { [weak self] in
            if $0 == "discard" { await self?.discard() }
        }
    }
    func requestClose() {
        guard saving == nil else { return }   // 导完或取消了再关
        guard isUnsaved else { Task { await discard() }; return }
        ask(Question(title: tr("保存这段录制？"), detail: tr("不保存就会丢失。"),
                     buttons: [.init(id: "discard", title: tr("不保存"), role: .destructive), .init(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "save", title: tr("保存…"), role: .primary)])) { [weak self] in
            if $0 == "discard" { await self?.discard() }
            guard $0 == "save", let self, (try? await saveNow()) != nil else { return }
            await discard()
        }
    }
    private func ask(_ question: Question, then: @escaping @MainActor (String) async -> Void) {
        guard asking == nil, !isClosed else { return }
        pause()
        asking = Task {
            let answer = await prompts.ask(question).button
            guard owner.isActive, !isClosed else { return }   // 停用时按「取消」返回，那不是用户的意思
            asking = nil
            await then(answer)
        }
    }

    /// 关窗，并删掉自己那份片段。存走的动图与用户的原视频都不受影响。可以重复调用。
    func discard() async {
        if closing == nil {
            closing = Task {
                _ = await saving?.value; await guessing?.value; await sampling?.value
                if let kept { try? kept.library.remove(kept.id) }
                hold?.release(); hold = nil
                onClose(self)
            }
            asking?.cancel(); saving?.cancel(); guessing?.cancel(); sampling?.cancel()
            window?.close(); player?.close()
            window = nil; view = nil; player = nil; panel = nil; foot = nil
            source.close()
        }
        await closing?.value
    }
}
