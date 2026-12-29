import Contracts
import Foundation
import LiveCapture
import Words

/// 长截图：框一块要滚动的内容，用户自己向下或向右滚，停稳一次接一段。不依赖普通截图与编辑，它们开着才多出那几个按钮。
@MainActor public final class ScrollComponent: Component {
    public nonisolated static let start: ActionID = "capture.scroll.start"
    public nonisolated static let horizontal: ActionID = "capture.scroll.horizontal"
    public nonisolated static let manifest = ComponentManifest(
        id: "capture.scroll", title: name("长截图"), summary: tr("向下或向右滚动，拼成一张长图"), enabledByDefault: false,
        actions: [
            ActionDescriptor(id: start, title: name("长截图"), aliases: synonyms("滚动截图、长图、滚动长图"), symbol: "arrow.up.and.down.text.horizontal", usesTarget: true,
                             entries: [.menu, .search, .hotkey, .selectionToolbar],
                             requires: [Capability.liveCapture.id, Capability.prompts.id, Capability.files.id, Capability.dataFolder.id, Capability.workload.id, Capability.clipboard.id],
                             permissions: [.screenCapture], onRepeat: .reveal, controls: [.reveal, .finish], effects: [.capturesScreen, .startsLiveCapture], placement: .init(.more, 50),
                             failureTitle: tr(key: .init("capture.scroll.failed", defaultValue: "长截图", comment: "没截成时提示的标题，英文要说没做成"))),
            ActionDescriptor(id: horizontal, title: name("横向长截图"), symbol: "arrow.left.and.right", usesTarget: true,
                             entries: [.menu, .search, .hotkey, .selectionToolbar],
                             requires: [Capability.liveCapture.id, Capability.prompts.id, Capability.files.id, Capability.dataFolder.id, Capability.workload.id, Capability.clipboard.id],
                             permissions: [.screenCapture], onRepeat: .reveal, controls: [.reveal, .finish], effects: [.capturesScreen, .startsLiveCapture], placement: .init(.more, 51)),
            .fixedKey("capture.scroll.save", tr("保存"), in: .scrollResult, KeyCombo(1, .command)),
            .fixedKey("capture.scroll.copy", tr("复制"), in: .scrollResult, KeyCombo(8, .command)),
            .fixedKey("capture.scroll.close", tr("关闭"), in: .scrollResult, KeyCombo(13, .command), group: "close"),
            .fixedKey("capture.scroll.escape", tr("关闭"), in: .scrollResult, KeyCombo(53), group: "close"),
        ],
        optional: [Capability.handoff.id], permissions: [.screenCapture: tr("拼接时才读取屏幕")], storedData: [tr("长截图的暂存")], symbol: "arrow.up.and.down.text.horizontal",
        data: [DataDeclaration(kind: .cache, title: tr("长截图的暂存"))], scopeTitles: [.scrollResult: tr("长截图结果")])

    private let context: ComponentContext
    private(set) var run: ScrollRun?
    private var preparation: (call: InvocationID, bar: any LivePreparation)?
    private(set) var results: [LongResult] = []

    public init(context: ComponentContext) throws(ActionError) {
        self.context = context
        // 上次意外退出留下的分块没有用了。
        if let folder = try? context.service(.dataFolder).url(.cache) {
            for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: old) }
        }
    }

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        guard call.action == Self.start || call.action == Self.horizontal else { throw .notAccepted }
        var target: ScreenTarget?
        switch call.target {
        case .region?: target = call.target
        // 只框区域：整块屏换成同样大的区域，窗口请用户重新框。
        case .display(let display)?: target = .region(CGRect(x: 0, y: 0, width: display.pixelWidth, height: display.pixelHeight), on: display)
        default: break
        }
        // 没截到时「重新截」、一直在动时「缩小选区」，用的还是刚才那一块。
        var isAgain = false
        while let again = try await capture(call, at: target, isAgain: isAgain) { target = again; isAgain = true }
        return .empty
    }

    /// 返回要重新来的选区；nil 即结束。
    private func capture(_ call: Invocation, at target: ScreenTarget?, isAgain: Bool) async throws(ActionError) -> ScreenTarget? {
        let plan = LivePlan(title: call.action == Self.horizontal ? tr("横向长截图") : tr("长截图"), startTitle: tr("开始长截图"), modes: [.region], target: target, countsDown: false, frame: LiveFrameSpec(fps: 12, pixelFormat: .bgra, showsCursor: false),
                            note: call.source == .selectionToolbar ? tr("不含刚才的标注和遮挡") : nil)
        let services = try services(), root = try context.service(.dataFolder).url(.cache)
        guard case .started(let session) = try await prepare(plan, call) else { return nil }
        let run = ScrollRun(call, session, context.owner, prompts: services.prompts, workload: services.workload, root: root, isAgain: isAgain)
        self.run = run
        defer { run.settle(nil); self.run = nil }
        do throws(ActionError) {
            let (picture, ending) = try await run.run()
            let result = LongResult(picture, run.source, startedAt: run.startedAt, services) { [weak self] result in self?.results.removeAll { $0 === result } }
            results.append(result)
            run.settle(result)
            if let ended = Ended(ending.reason, failure: run.failure?.text, height: picture.height, horizontal: picture.format.horizontal) { result.tell(ended) } else { result.show() }
            return nil
        } catch {
            guard context.owner.isActive, !Task.isCancelled else { throw error }
            if run.isShrinking { return session.target }
            switch error {
            case .failed:
                run.settle(nil)   // 问的时候已经没有东西可存，停用、退出不能等着这里
                return try await askAgain(session.target, error, session.fault)
            case .stale:
                run.settle(nil)
                return try await askAgain(session.target, error, session.fault)
            default: throw error
            }
        }
    }
    /// 停在准备条上，直到开始或离开。
    private func prepare(_ plan: LivePlan, _ call: Invocation) async throws(ActionError) -> LiveOutcome {
        let bar = try await context.service(.liveCapture).prepare(plan, for: call)
        preparation = (call.id, bar)
        defer { preparation = nil }
        return try await bar.outcome()
    }
    private func services() throws(ActionError) -> LongResult.Services {
        LongResult.Services(owner: context.owner, files: try context.service(.files), prompts: try context.service(.prompts), workload: try context.service(.workload),
                            clipboard: try context.service(.clipboard), handoff: try? context.service(.handoff))
    }
    private func askAgain(_ target: ScreenTarget, _ error: ActionError, _ fault: LiveFault?) async throws(ActionError) -> ScreenTarget? {
        // 每种原因一整句，不在别处来的话后面补句号。
        let why: String? = switch error {
        case .failed(.file, _): tr("无法创建临时文件夹。")   // 走到这里的文件错误只有这一种
        case .failed where fault == .framingChanged: tr("窗口大小变了。")
        case .failed: Missed.allCases.first { $0.error == error }?.sentence ?? tr(key: .init("scroll.failed", defaultValue: "录制出错。", comment: "长截图没截到的原因，英文不说录制"))   // 采集起不来时给的就是这一句
        default: nil
        }
        let answer = await (try context.service(.prompts)).ask(Question(title: tr("没有截到画面"), detail: why ?? tr("开始后马上就停止了。"),
                                                                        buttons: [.init(id: "close", title: tr("关闭"), role: .cancel), .init(id: "again", title: tr("重新截"), role: .primary)]))
        if Task.isCancelled { throw .cancelled }
        return answer.button == "again" ? target : nil
    }

    /// 只管准备条；已经在截的，路由自己知道回得去。
    public func canReveal(_ session: InvocationID) -> Bool { preparation?.call == session && preparation?.bar.canReveal == true }
    public func canFinish(_ session: InvocationID) -> Bool { run?.call.id == session && run?.isStarting == true }
    public func control(_ control: SessionControl, session: InvocationID) {
        if control == .reveal, let preparation, preparation.call == session { preparation.bar.reveal(); return }
        guard let run, run.call.id == session else { return }
        switch control {
        case .reveal: run.session.reveal()
        case .finish: Task { await run.stop() }
        case .pause, .resume: break
        }
    }

    // MARK: 停用

    public var unsaved: [UnsavedItem] {
        let running = run.flatMap { run in
            run.isLive ? UnsavedItem(id: run.source.current, title: tr("长截图"), save: { () throws(ActionError) in try await run.save() }, detail: run.horizontal ? tr("拼接中，已拼 \(String(run.height)) 像素宽") : tr("拼接中，已拼 \(String(run.height)) 像素高"), savedLocation: { run.result?.savedURL }) : nil
        }
        return [running].compactMap(\.self) + results.filter { $0.isUnsaved }.map { result in
            UnsavedItem(id: result.source.current, title: tr("长截图"), save: { () throws(ActionError) in try await result.saveNow() }, detail: result.picture.format.horizontal ? tr("\(String(result.picture.height)) 像素宽，未保存") : tr("\(String(result.picture.height)) 像素高，未保存"),
                        savedLocation: { result.savedURL }, reveal: { [weak result] in result?.show() })
        }
    }
    public func shutdown() async throws(ActionError) {
        if let run { await run.stop(); await run.settled() }
        for result in results { await result.discard() }
    }
}
extension Identifier where Tag == ScopeTag {
    /// 长截图的完成窗。
    static var scrollResult: Self { "scrollResult" }
}
