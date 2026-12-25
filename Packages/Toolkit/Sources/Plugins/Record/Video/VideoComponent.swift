import Contracts
import Foundation
import LiveCapture
import Look
import RecordCommon
import Words

/// 录屏：预览、倒计时、录制、出一个 MP4。录好的先放在恢复目录里，用户存走或明说不要才删。
@MainActor public final class RecordVideo: Component {
    public nonisolated static let start: ActionID = "record.video.start", recover: ActionID = "record.video.recover"
    public nonisolated static let manifest = ComponentManifest(
        id: "record.video", title: name("视频"), summary: "可录声音", enabledByDefault: false,
        actions: [
            ActionDescriptor(id: start, title: name("录屏"), aliases: synonyms("录制屏幕、录视频、屏幕录制"), symbol: "video", produces: [.empty], usesTarget: true,
                             entries: [.menu, .search, .hotkey, .selectionToolbar, .livePrep],
                             requires: [Capability.liveCapture.id, Capability.prompts.id, Capability.files.id, Capability.dataFolder.id, Capability.workload.id],
                             permissions: [.screenCapture], onRepeat: .reveal, controls: [.reveal, .pause, .resume, .finish],
                             effects: [.capturesScreen, .recordsAudio, .startsLiveCapture, .writesFile], placement: .init(.more, 60),
                             failureTitle: "录屏", entryTitles: [.livePrep: "视频"]),
            ActionDescriptor(id: recover, title: name("恢复没录完的视频…"), aliases: synonyms("恢复录屏"), symbol: "clock.arrow.circlepath", entries: [.search, .settings, .resume],
                             requires: [Capability.prompts.id, Capability.files.id, Capability.dataFolder.id], onRepeat: .reveal, placement: .init(.more, 61)),
            .fixedKey("record.video.save", "保存", in: .recordResult, KeyCombo(1, .command)),
            .fixedKey("record.video.play", "播放或暂停", in: .recordResult, KeyCombo(49, [])),
            .fixedKey("record.video.close", "关闭", in: .recordResult, KeyCombo(13, .command), group: "close"),
            .fixedKey("record.video.escape", "关闭", in: .recordResult, KeyCombo(53, []), group: "close"),
        ],
        optional: [Capability.handoff.id], permissions: [.screenCapture: "录制时才读取屏幕。"], storedData: ["没录完的视频"], symbol: "video",
        surfaces: [.livePrep], resume: recover, data: [DataDeclaration(kind: .recovery, title: "没录完的视频", recover: recover)], scopeTitles: [.recordResult: "录制结果"])

    private let context: ComponentContext
    private(set) var take: Take?
    private var preparation: (call: InvocationID, bar: any LivePreparation)?
    private(set) var results: [VideoResult] = []
    /// 交给动图之后还没结束的那一次。
    private var handing: Task<Void, Never>?

    public init(context: ComponentContext) throws(ActionError) { self.context = context }

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch call.action {
        case Self.start:
            var target = call.target
            // 没录到时「重新录」用的还是刚才那个目标。
            while let again = try await record(call, at: target) { target = again }
        case Self.recover: try await recover(call)
        default: throw .notAccepted
        }
        return .empty
    }

    // MARK: 录

    /// 返回要重新录的目标；nil 即结束。
    private func record(_ call: Invocation, at target: ScreenTarget?) async throws(ActionError) -> ScreenTarget? {
        let live = try context.service(.liveCapture), library = ClipLibrary(try context.service(.dataFolder).url(.recovery))
        let session: any LiveSession
        switch try await prepare(live, call, target) {
        case .left(let item, let target): handOver(to: ActionID(item), target); return nil
        case .started(let started): session = started
        }
        let take = Take(call, session, library, try context.service(.prompts))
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
            guard context.owner.isActive, !Task.isCancelled else { throw .cancelled }   // 停用时片段留在恢复目录里，不丢
            let result = try open(clip, take.source)
            result.gap = take.gap
            take.settle(result)
            if let ended = Ended(ending, take.failure) { result.tell(ended) } else { result.show() }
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
        // 动图组件开着才查得到。「打开视频…」也在这个入口，但它不要屏幕位置。
        let other = (try? context.service(.handoff))?.actions(at: .livePrep, for: .empty, target: nil).first { $0.usesTarget }
        let items: [LiveBarItem] = other.map { [.segment(label: "输出", options: [.init(id: Self.start.rawValue, title: "视频"), .init(id: $0.id.rawValue, title: $0.entryTitles[.livePrep] ?? $0.title)],
                                                          selected: Self.start.rawValue)] } ?? []
        return LivePlan(title: "录屏", target: target, audio: [.system, .microphone], frame: LiveFrameSpec(fps: 30), items: items,
                        note: call.source == .selectionToolbar ? "不含刚才的标注和遮挡" : nil, refusal: { ClipWriter.takes($0) ? nil : "范围太大，缩小后再录" })
    }
    /// 换成动图。不等它：这次调用不结束，用户在那边切回「视频」就只会回到这一次。
    private func handOver(to action: ActionID, _ target: ScreenTarget?) {
        guard let handoff = try? context.service(.handoff), let prompts = try? context.service(.prompts) else { return }
        handing = Task {
            do throws(ActionError) { try await handoff.perform(action, at: .livePrep, input: .empty, version: nil, target: target) } catch { await prompts.explain(error) }
        }
    }
    /// - Parameter failure: 哪一种毛病；说不出原因的是 nil。
    func askAgain(_ target: ScreenTarget, _ error: ActionError, _ failure: ClipWriter.Failure?) async throws(ActionError) -> ScreenTarget? {
        // 说得出原因就照说。看种类，不认字：字会跟着界面语言变。
        let why: String? = if failure != nil, case .failed(_, let text) = error { text } else { nil }
        let answer = await (try context.service(.prompts)).ask(Question(title: "没有录到画面", detail: why.map { "\($0)。" } ?? "开始后马上就停止了。", icon: .recordFailure,
                                                                        buttons: [.init(id: "close", title: "关闭", role: .cancel), .init(id: "again", title: "重新录", role: .primary)]))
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

    // MARK: 结果

    private func open(_ clip: Clip, _ source: ContentSource) throws(ActionError) -> VideoResult {
        let result = VideoResult(clip, source, ClipLibrary(try context.service(.dataFolder).url(.recovery)), context.owner, files: try context.service(.files), prompts: try context.service(.prompts),
                                 handoff: try? context.service(.handoff)) { [weak self] result in self?.results.removeAll { $0 === result } }
        results.append(result)
        return result
    }

    // MARK: 恢复

    /// 正在录的与开着窗的，不算没录完。
    var busy: Set<UUID> { Set(results.map(\.clip.id) + [take?.clip].compactMap(\.self)) }
    public static func wantsResume(_ probe: ResumeProbe) -> Bool { probe.folder(.recovery).map { !ClipLibrary.isEmpty($0) } ?? false }

    private func recover(_ call: Invocation) async throws(ActionError) {
        let library = ClipLibrary(try context.service(.dataFolder).url(.recovery)), prompts = try context.service(.prompts)
        let (clips, broken) = await library.scan(except: busy)
        guard !clips.isEmpty || !broken.isEmpty else {
            if call.source != .resume { _ = await prompts.ask(Question(title: "没有没录完的视频", buttons: [.init(id: "later", title: "关闭", role: .cancel)])) }
            return
        }
        let delete = Question.Button(id: "delete", title: "删除", role: .destructive), later = Question.Button(id: "later", title: "以后", role: .cancel)
        let question: Question
        if clips.isEmpty {
            question = Question(title: "没录完的视频无法恢复", detail: broken.count == 1 ? "文件没有写完。" : "\(broken.count) 个文件没有写完。", icon: .recordFailure, buttons: [later, delete])
        } else {
            let total = clips.reduce(Duration.zero) { $0 + $1.elapsed }.clockText
            let what = clips.count > 1 ? "有 \(clips.count) 个，共 \(total)。" : clips[0].isWhole ? "录了 \(total)，没有保存。" : "意外退出前录了 \(total)，最后几秒可能缺失。"
            question = Question(title: "恢复没录完的视频？", detail: broken.isEmpty ? what : "\(what)另有 \(broken.count) 个无法恢复，已可删除。",
                                buttons: [delete, later, .init(id: "recover", title: "恢复", role: .primary)])
        }
        let answer = await prompts.ask(question).button
        if Task.isCancelled { throw .cancelled }
        // 问的时候可能又从别处打开了。
        switch answer {
        case "delete": for id in clips.map(\.id) + broken where !busy.contains(id) { try? library.remove(id) }
        case "recover": for clip in clips where !busy.contains(clip.id) { try open(clip, ContentSource()).show() }
        default: break
        }
    }

    // MARK: 停用

    public var unsaved: [UnsavedItem] {
        let recording = take.flatMap { take in
            take.isLive ? UnsavedItem(id: take.source.current, title: "录屏", save: { () throws(ActionError) in try await take.save() }, detail: "录制中，已录 \(take.elapsed.clockText)", savedLocation: { take.result?.savedURL }) : nil
        }
        return [recording].compactMap(\.self) + results.filter { $0.isUnsaved }.map { result in
            UnsavedItem(id: result.source.current, title: "录屏", save: { () throws(ActionError) in try await result.saveNow() }, detail: "\(result.clip.elapsed.clockText)，未保存", savedLocation: { result.savedURL })
        }
    }
    public func shutdown() async throws(ActionError) {
        handing?.cancel(); handing = nil
        if let take { await take.stop(); await take.settled() }
        // 用户已经答过「不保存」，还开着的就是不要的。录到一半的不在这里，仍留在恢复目录里。
        for result in results { await result.discard() }
    }
}
