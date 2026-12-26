import AppKit
import Contracts
import Look
import RecordCommon
import Words

/// 录好的一段：给它一扇窗，存走、转成动图或不要。没存之前片段一直在恢复目录里。
@MainActor final class VideoResult: ResultCommands {
    /// 正式的窗口；测试换成不显示的。
    static var makeWindow: @MainActor (ResultView, any ResultCommands) -> any ResultPresenting = { ResultWindow($0, title: tr("视频"), commands: $1) }

    let clip: Clip, source: ContentSource
    private(set) var savedURL: URL?
    private var closing: Task<Void, Never>?
    var isClosed: Bool { closing != nil }
    /// 结尾缺了什么：不能让人以为录全了（LIT-03、VID-07）。
    var gap: String?
    var isUnsaved: Bool { savedURL == nil && !isClosed }
    private let owner: Owner, library: ClipLibrary, files: any FileAccess, prompts: any Prompts, handoff: (any ActionHandoff)?, onClose: (VideoResult) -> Void
    private(set) var view: ResultView?, window: (any ResultPresenting)?, player: ClipPlayer?
    private var hold: Hold?, saving: Task<Result<Void, ActionError>, Never>?, isFailed = false
    /// 正开着的询问；同时只有一个。
    private var asking: Task<Void, Never>?
    private var converting: [Task<Void, Never>] = [], watch: Subscription?

    init(_ clip: Clip, _ source: ContentSource, _ library: ClipLibrary, _ owner: Owner, files: any FileAccess, prompts: any Prompts, handoff: (any ActionHandoff)?, onClose: @escaping (VideoResult) -> Void) {
        self.clip = clip; self.source = source; self.owner = owner; self.library = library; self.files = files; self.prompts = prompts; self.handoff = handoff; self.onClose = onClose
        hold = owner.ledger.hold(label: tr("未保存的录制"), bytes: Int(clip.bytes), for: owner)
    }

    // MARK: 窗口

    func show() {
        guard !isClosed else { return }
        if window == nil {
            guard let video = LocalVideo(clip.url) else { return }   // 片段都在恢复目录里，不会不是
            let player = ClipPlayer(video, duration: clip.elapsed)
            let view = ResultView(title: tr("视频"), detail: tr("\(String(clip.width)) × \(String(clip.height))，\(Words.size(clip.bytes))"), stage: PlayerView(player.player),
                                  ratio: CGFloat(clip.width) / CGFloat(max(1, clip.height)), foot: PlaybackBar(player, hasAudio: clip.hasAudio))
            self.player = player; self.view = view
            if let gap { view.toast = .init(.warning, gap) }
            watch = handoff?.changes.observe { [weak self] in self?.arrange() }
            arrange()
            window = Self.makeWindow(view, self)
        }
        window?.show()
    }
    private var offered: [ActionID]?
    private func arrange(always: Bool = false) {
        let others = handoff?.actions(at: .resultPanel, for: .video, target: nil) ?? []
        guard always || others.map(\.id) != offered else { return }   // 不相干的变化不重建，免得丢了键盘焦点
        offered = others.map(\.id)
        let save = FloatingBarButton(isFailed ? tr("重试") : tr("保存…"), height: 32) { [weak self] in self?.save() }
        save.isEnabled = saving == nil
        view?.buttons = (savedURL == nil ? [FloatingBarButton(tr("放弃"), symbol: "trash") { [weak self] in self?.askDiscard() }] : [])
            + others.map { action in LabeledButton(action.entryTitles[.resultPanel] ?? action.title, symbol: action.symbol, isPrimary: false) { [weak self] in self?.convert(action.id) } } + [save]
    }
    func togglePlay() { player?.toggle() }

    // MARK: 存

    func save() { Task { try? await saveNow() } }   // 失败写在窗里
    /// 已经在存就等那一次。取消抛 `.cancelled`，内容不变。
    func saveNow() async throws(ActionError) {
        if isClosed { throw .stale }
        if let saving { return try await saving.value.get() }
        show()
        let task = Task { await write() }
        saving = task
        arrange(always: true)
        let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        saving = nil
        if !isClosed { arrange(always: true) }
        try result.get()
    }
    private func write() async -> Result<Void, ActionError> {
        do throws(ActionError) {
            let file = try await files.save(suggestedName: name, type: "public.mpeg-4", onChosen: { [weak self] in self?.view?.toast = nil }) { [clip] in try await ClipLibrary.copy(clip, to: $0) }
            savedURL = file.url; isFailed = false
            library.markSaved(clip.id)
            hold?.release(); hold = nil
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
    /// 「录屏 12-24 09.41.mp4」。冒号在访达里不能用。
    var name: String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "MM-dd HH.mm"
        return tr("录屏 \(format.string(from: clip.startedAt)).mp4")
    }

    // MARK: 问

    /// 自己停下的：先说清为什么停、保住了多少。
    func tell(_ ended: Ended) {
        ask(Question(title: ended.title, detail: ended.detail, icon: .recordFailure, buttons: [.init(id: "discard", title: tr("放弃"), role: .destructive), .init(id: "open", title: ended.isFull ? tr("换个位置…") : tr("查看"), role: .primary, isEscape: true)])) { [weak self] answer in
            if answer == "discard" { await self?.discard(); return }
            self?.show()
            if ended.isFull { self?.save() }
        }
    }
    private func askDiscard() {
        ask(Question(title: tr("放弃这段录制？"), detail: tr("已录 \(clip.elapsed.clockText)，放弃后无法找回。"), buttons: [.init(id: "discard", title: tr("放弃"), role: .destructive), .init(id: "cancel", title: tr("取消"), role: .cancel)])) { [weak self] in
            if $0 == "discard" { await self?.discard() }
        }
    }
    func requestClose() {
        guard saving == nil else { return }   // 存完再关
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
        player?.pause()
        asking = Task {
            let answer = await prompts.ask(question).button
            guard owner.isActive, !isClosed else { return }   // 停用时按「取消」返回，那不是用户的意思
            asking = nil
            await then(answer)
        }
    }

    // MARK: 转成动图、结束

    /// 对方返回时已有自己的一份，在那之前这个文件不能删。
    private func convert(_ action: ActionID) {
        guard let handoff else { return }
        player?.pause()
        let file = FileRef(clip.url, grant: .ownExport)
        converting.append(Task { [weak self] in
            do throws(ActionError) { try await handoff.perform(action, at: .resultPanel, input: .video(file), version: nil, target: nil) } catch {
                if case .failed(let code, let text) = error, code != .told { self?.view?.toast = .init(.failure, text) }
            }
        })
    }
    /// 关窗并删掉暂存的片段。存走的那一份不受影响。可以重复调用。
    func discard() async {
        if closing == nil {
            closing = Task {
                _ = await saving?.value
                for task in converting { await task.value }
                try? library.remove(clip.id)
                hold?.release(); hold = nil
                onClose(self)
            }
            asking?.cancel(); saving?.cancel()
            watch = nil
            window?.close(); player?.close()
            window = nil; view = nil; player = nil
            source.close()
        }
        if !owner.isActive { converting.forEach { $0.cancel() } }   // 停用时不等对方做完
        await closing?.value
    }
}
