import Contracts
import Foundation
import LiveCapture
import RecordCommon
import Words

/// 动图：录一段无声的，或从视频里取一段，在同一扇窗里选尺寸、帧率再导出。转换不碰屏幕，录屏组件关着也能用。
@MainActor public final class RecordGIF: Component {
    public nonisolated static let start: ActionID = "record.gif.start", convert: ActionID = "record.gif.convert", openFile: ActionID = "record.gif.openFile"
    private nonisolated static let needs: Set<CapabilityID> = [Capability.prompts.id, Capability.files.id, Capability.dataFolder.id, Capability.workload.id]
    public nonisolated static let manifest = ComponentManifest(
        id: "record.gif", title: name("动图"), summary: tr("无声，最长 30 秒"), enabledByDefault: false,
        actions: [
            ActionDescriptor(id: start, title: name("录动图"), aliases: synonyms("录制动图、GIF"), symbol: "play.square.stack", produces: [.empty], usesTarget: true,
                             entries: [.menu, .search, .hotkey, .selectionToolbar, .livePrep], requires: needs.union([Capability.liveCapture.id]),
                             permissions: [.screenCapture], onRepeat: .reveal, controls: [.reveal, .pause, .resume, .finish],
                             effects: [.capturesScreen, .startsLiveCapture, .writesFile], placement: .init(.more, 62), failureTitle: tr(key: .init("record.gif.failed", defaultValue: "录动图", comment: "没录成时提示的标题，英文要说没做成")), entryTitles: [.livePrep: tr("动图")]),
            // 只打开一扇窗，写文件是用户在窗里点了「保存…」才有的事，所以外部入口也能用。
            ActionDescriptor(id: convert, title: name("转成动图"), symbol: "play.square.stack", accepts: [.video, .file], entries: [.resultPanel, .intake, .service], requires: needs, onRepeat: .startAnother),
            ActionDescriptor(id: openFile, title: name("视频转成动图…"), aliases: synonyms("视频转 GIF、转 GIF"), symbol: "film", entries: [.menu, .search, .hotkey, .livePrep], requires: needs, onRepeat: .startAnother,
                             effects: [.writesFile], placement: .init(.more, 63), entryTitles: [.livePrep: tr("打开视频…")]),
            // 与视频的结果窗是同一套键，固定按键页上由那边列出，这里再列就成了两遍。
            .fixedKey("record.gif.save", tr("保存"), in: .recordResult, KeyCombo(1, .command), isListed: false),
            .fixedKey("record.gif.play", tr("播放或暂停"), in: .recordResult, KeyCombo(49, []), isListed: false),
            .fixedKey("record.gif.close", tr("关闭"), in: .recordResult, KeyCombo(13, .command), isListed: false),
            .fixedKey("record.gif.escape", tr("关闭"), in: .recordResult, KeyCombo(53, []), isListed: false),
        ],
        optional: [Capability.handoff.id, Capability.preferences.id], permissions: [.screenCapture: tr("录制时才读取屏幕。")], storedData: [tr("录动图的暂存")], symbol: "play.square.stack",
        surfaces: [.livePrep], data: [DataDeclaration(kind: .cache, title: tr("录动图的暂存"))], scopeTitles: [.recordResult: tr("录制结果")])

    private let context: ComponentContext
    private(set) var take: GIFTake?
    private var preparation: (call: InvocationID, bar: any LivePreparation)?
    private(set) var results: [GIFResult] = []
    /// 从准备条上离开之后做的事：换成录屏，或打开视频。
    private var leaving: [UUID: Task<Void, Never>] = [:]
    private var options: GIFOptions

    public init(context: ComponentContext) throws(ActionError) {
        self.context = context
        options = ((try? context.service(.preferences).load(GIFOptions.self) { _, data in try JSONDecoder().decode(GIFOptions.self, from: data) }) ?? GIFOptions()).checked
        // 上次意外退出留下的录像不恢复。不等到录的时候：只转换视频的人也不该一直留着它。
        if let folder = try? context.service(.dataFolder).url(.cache) {
            for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: old) }
        }
    }

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch (call.action, call.input) {
        case (Self.start, _):
            var target = call.target
            // 没录到时「重新录」用的还是刚才那个目标。
            while let again = try await record(call, at: target) { target = again }
        case (Self.convert, .video(let file)), (Self.convert, .file(let file)):
            if file.grant == .ownExport { try await adopt(file) } else { try await convert(file) }
        case (Self.openFile, _): try await convert(nil)
        default: throw .notAccepted
        }
        return .empty
    }

    /// 放片段的地方。
    private func library() throws(ActionError) -> ClipLibrary { ClipLibrary(try context.service(.dataFolder).url(.cache)) }

    // MARK: 录

    /// 返回要重新录的目标；nil 即结束。
    private func record(_ call: Invocation, at target: ScreenTarget?) async throws(ActionError) -> ScreenTarget? {
        let live = try context.service(.liveCapture), library = try library()
        let session: any LiveSession
        switch try await prepare(live, call, target) {
        case .left(let item, let target):
            leave { gif throws(ActionError) in
                if item == Self.openFile.rawValue { return try await gif.convert(nil) }
                _ = try await gif.context.service(.handoff).perform(ActionID(item), at: .livePrep, input: .empty, version: nil, target: target)
            }
            return nil
        case .started(let started): session = started
        }
        let take = GIFTake(call, session, library, try context.service(.prompts))
        self.take = take
        defer { take.settle(nil); self.take = nil }
        let ending: LiveEnding
        do throws(ActionError) {
            ending = try await take.run(workload: try context.service(.workload))
        } catch {
            await session.stop()
            // 写入的一方备好了却开始不了：没有画面，或目标刚好不在了。
            switch error {
            case .failed where take.isReady, .stale where take.isReady: return try await askAgain(session.target, error, take.failure)
            default: throw error
            }
        }
        do throws(ActionError) {
            let clip = try await take.finish(ending)
            guard context.owner.isActive, !Task.isCancelled, let video = await VideoFile.open(clip.url) else {
                take.drop(.broken)
                throw context.owner.isActive && !Task.isCancelled ? .failed(.capture, tr("录制出错")) : .cancelled
            }
            // 打开文件时可能刚好停用。
            guard context.owner.isActive, !Task.isCancelled else { take.drop(); throw .cancelled }
            let result = try open(video, .init(id: clip.id, bytes: clip.bytes, library: library), startedAt: clip.startedAt, source: take.source)
            result.gap = take.gap
            take.settle(result)
            if let ended = Ended(ending, take.failure) { result.tell(ended) } else { result.show(isFull: take.isFull) }
            return nil
        } catch {
            guard case .failed = error, take.clip == nil, context.owner.isActive, !Task.isCancelled else { throw error }
            take.settle(nil)   // 片段已经没了：问的时候不能还算「录制中」，否则停用、退出会去保存它，一直等到这里答完
            return try await askAgain(session.target, error, take.failure)
        }
    }
    /// 停在准备条上，直到开始或离开。
    private func prepare(_ live: any LiveCaptureService, _ call: Invocation, _ target: ScreenTarget?) async throws(ActionError) -> LiveOutcome {
        let bar = try await live.prepare(plan(call, target), for: call)
        preparation = (call.id, bar)
        defer { preparation = nil }
        return try await bar.outcome()
    }
    private func plan(_ call: Invocation, _ target: ScreenTarget?) -> LivePlan {
        // 录屏组件开着才查得到，它排在前面。
        let other = (try? context.service(.handoff))?.actions(at: .livePrep, for: .empty, target: nil).first { $0.usesTarget }
        let kinds: [LiveBarItem] = other.map { [.segment(label: tr("输出"), options: [.init(id: $0.id.rawValue, title: $0.entryTitles[.livePrep] ?? $0.title), .init(id: Self.start.rawValue, title: tr("动图"))],
                                                          selected: Self.start.rawValue)] } ?? []
        // 成品长边至多 960，留两倍供缩小时取样。
        return LivePlan(title: gifRecording, target: target, frame: LiveFrameSpec(fps: 15, maxLongEdge: 1920), items: kinds + [.button(id: Self.openFile.rawValue, title: tr("打开视频…"), symbol: "film")],
                        note: call.source == .selectionToolbar ? tr("不含刚才的标注和遮挡") : nil, refusal: { ClipWriter.takes($0) ? nil : tr("范围太大，缩小后再录") })
    }
    /// 离开准备条去做别的。不等它：这次调用不结束，用户在那边切回来就只会回到这一次。
    private func leave(for next: @escaping @MainActor (RecordGIF) async throws(ActionError) -> Void) {
        let id = UUID()
        leaving[id] = Task {
            do throws(ActionError) { try await next(self) } catch { await (try? context.service(.prompts))?.explain(error) }
            leaving[id] = nil
        }
    }
    /// - Parameter failure: 哪一种毛病；说不出原因的是 nil。
    func askAgain(_ target: ScreenTarget, _ error: ActionError, _ failure: ClipWriter.Failure?) async throws(ActionError) -> ScreenTarget? {
        // 说得出原因就照说。看种类，不认字：字会跟着界面语言变。磁盘和存盘的错可能出在别的环节，以错误码为准。
        let why: String? = switch (error, failure) {
        case (_, nil): nil
        case (.failed(.diskFull, _), _): tr("磁盘已满。")
        case (.failed(.file, _), _): tr("存不到这里，换个文件夹。")
        case (.failed, .overloaded?): tr("处理不过来。")
        case (.failed, _): tr("录制出错。")
        default: nil
        }
        let answer = await (try context.service(.prompts)).ask(Question(title: tr("没有录到画面"), detail: why ?? tr("开始后马上就停止了。"), icon: .recordFailure,
                                                                        buttons: [.init(id: "close", title: tr("关闭"), role: .cancel), .init(id: "again", title: tr("重新录"), role: .primary)]))
        if Task.isCancelled { throw .cancelled }
        return answer.button == "again" ? target : nil
    }

    public func canReveal(_ session: InvocationID) -> Bool { preparation?.call == session && preparation?.bar.canReveal == true }
    public func canFinish(_ session: InvocationID) -> Bool { take?.call.id == session && take?.isStarting == true }
    public func control(_ control: SessionControl, session: InvocationID) {
        if control == .reveal, canReveal(session) { preparation?.bar.reveal(); return }
        guard let take, take.call.id == session else { return }
        switch control {
        case .reveal: take.session.reveal()
        case .pause: take.pause()
        case .resume: take.resume()
        case .finish: Task { await take.stop() }
        }
    }

    // MARK: 转换

    /// 用户的视频：只在原处读，从不复制、改动或删除。打不开就问要不要换一个。
    /// - Parameter file: nil 即先请用户选。
    private func convert(_ file: FileRef?) async throws(ActionError) {
        let files = try context.service(.files), prompts = try context.service(.prompts)
        var file = file
        while true {
            let picked: FileRef
            if let file { picked = file } else { picked = try await files.pick(FilePick(kind: .file(["public.movie"]))) }
            let video = await VideoFile.open(picked.url)
            if Task.isCancelled { throw .cancelled }
            if let video { try open(video, nil, startedAt: Date(), source: ContentSource()).show(); return }
            let answer = await prompts.ask(Question(title: String(format: tr(key: .init("gif.unopened", defaultValue: "打不开「%1$@」", comment: "提示窗的标题，英文每个实词大写。占位是文件名")), picked.url.lastPathComponent), detail: tr("文件损坏或格式不支持。"), icon: .recordFailure,
                                                    buttons: [.init(id: "cancel", title: tr("取消"), role: .cancel), .init(id: "again", title: tr("换一个视频…"), role: .primary)]))
            guard answer.button == "again", !Task.isCancelled else { throw .cancelled }
            file = nil
        }
    }
    /// 别的组件交来的暂存：返回之后对方随时会删，所以先留一份自己的。
    private func adopt(_ file: FileRef) async throws(ActionError) {
        let library = try library(), id = UUID(), place = library.movie(id)
        var video: VideoFile?
        do throws(ActionError) {
            try await context.owner.run(tr("复制视频"), work: {
                do {
                    try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    try FileManager.default.copyItem(at: file.url, to: place)   // 同一个卷上是克隆，不占空间
                } catch { throw GIFExport.explain(error, else: tr("视频打不开")) }
            }) { _ in }
            video = await VideoFile.open(place)
            if Task.isCancelled { throw .cancelled }
            guard let video else { throw .failed(.capture, tr("视频打不开")) }
            let bytes = ((try? FileManager.default.attributesOfItem(atPath: place.path))?[.size] as? NSNumber)?.int64Value ?? 0
            try open(video, .init(id: id, bytes: bytes, library: library), startedAt: Date(), source: ContentSource()).show()
        } catch {
            try? library.remove(id)
            throw error
        }
    }

    // MARK: 窗口

    @discardableResult private func open(_ video: VideoFile, _ kept: GIFResult.Kept?, startedAt: Date, source: ContentSource) throws(ActionError) -> GIFResult {
        let result = GIFResult(video, kept, startedAt: startedAt, source, options, context.owner, files: try context.service(.files), prompts: try context.service(.prompts), workload: try context.service(.workload)) { [weak self] in
            self?.options = $0
            try? self?.context.service(.preferences).save($0)
        } onClose: { [weak self] result in self?.results.removeAll { $0 === result } }
        results.append(result)
        return result
    }

    // MARK: 停用

    public var unsaved: [UnsavedItem] {
        let recording = take.flatMap { take in
            take.isLive ? UnsavedItem(id: take.source.current, title: gifRecording, save: { () throws(ActionError) in try await take.save() }, detail: tr("录制中，已录 \(take.elapsed.clockText)"), savedLocation: { take.result?.savedURL }) : nil
        }
        return [recording].compactMap(\.self) + results.filter { $0.isUnsaved }.map { result in
            UnsavedItem(id: result.source.current, title: tr("动图"), save: { () throws(ActionError) in try await result.saveNow() }, detail: tr("\(result.video.duration.clockText)，未保存"), savedLocation: { result.savedURL })
        }
    }
    public func shutdown() async throws(ActionError) {
        for task in leaving.values { task.cancel() }
        if let take { await take.stop(); await take.settled() }
        for result in results { await result.discard() }
        for task in leaving.values { await task.value }
    }
}
