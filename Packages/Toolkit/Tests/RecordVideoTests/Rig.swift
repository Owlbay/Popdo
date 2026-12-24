import AppKit
import Contracts
import CoreVideo
import Foundation
import LiveCapture
@testable import RecordCommon
@testable import RecordVideo
import Testing
import ToolkitTestSupport

/// 结果窗的替身：只记开了没有。
@MainActor final class Headless: ResultPresenting {
    let view: ResultView
    private(set) var shows = 0, isClosed = false
    init(_ view: ResultView) { self.view = view }
    func show() { shows += 1 }
    func close() { isClosed = true }
}
/// 交接替身：测试决定各入口查得到什么。正式路由的限制由路由自己的测试管。
@MainActor final class Handoff: ActionHandoff {
    let changes = ChangeSignal()
    var offers: [EntryID: [ActionDescriptor]] = [:]
    private(set) var calls: [(action: ActionID, entry: EntryID, input: Content, target: ScreenTarget?)] = []
    var answer: () async -> ActionError? = { nil }
    func actions(at entry: EntryID, for kind: Content.Kind, target: ScreenTarget?) -> [ActionDescriptor] { (offers[entry] ?? []).filter { $0.accepts.contains(kind) } }
    func perform(_ action: ActionID, at entry: EntryID, input: Content, version: ContentVersion?, target: ScreenTarget?) async throws(ActionError) -> Content {
        calls.append((action, entry, input, target))
        if let error = await answer() { throw error }
        return .empty
    }
}

/// 录屏组件接上全部替身：采集、询问、文件、目录、交接都是假的，编码与写盘是真的。
@MainActor final class Rig {
    let bench: Bench, live: FakeLiveCapture, fakes: HostFakes, handoff = Handoff(), pressure: FakePressure
    let id: ComponentID = "record.video"
    init() throws {
        VideoResult.makeWindow = { view, _ in Headless(view) }
        bench = Bench([PluginManifest(id: "record", title: "录制", components: [RecordVideo.manifest])], types: [RecordVideo.self], grace: .seconds(3))   // 真的编码与封装，机器忙时 200 毫秒收不完
        live = bench.addLiveCapture()
        fakes = bench.addHostServices()
        pressure = bench.addWorkload().pressure
        bench.capabilities.register(.handoff) { [handoff] _ in handoff }
        try bench.runtime.enable(["record.video"])
    }
    var component: RecordVideo { bench.instance(RecordVideo.self)! }
    var session: FakeLiveSession { live.session! }
    var results: [VideoResult] { bench.instance(RecordVideo.self)?.results ?? [] }
    var asked: [String] { fakes.prompts.asked.map(\.title) }
    var bar: RecordBar { session.attached!.view as! RecordBar }
    /// 恢复目录里有几段。
    var clips: [UUID] { fakes.folders.existing(.recovery, of: id).map(ClipLibrary.stored) ?? [] }
    var library: ClipLibrary { get throws { ClipLibrary(try fakes.folders.make(.recovery, for: id)) } }

    /// 发起录屏，停在准备条上。
    func prepare(from entry: EntryID = .menu, target: ScreenTarget? = nil) async throws -> Task<Result<Content, ActionError>, Never> {
        let count = live.plans.count, task = try bench.router.start(Invocation(action: RecordVideo.start, source: entry, target: target))
        #expect(await eventually { self.live.plans.count > count })
        return task
    }
    /// 准备好就开始，录下几帧。
    func record(_ seconds: Double = 1, audio: LiveAudio = LiveAudio(), from entry: EntryID = .menu) async throws -> Task<Result<Content, ActionError>, Never> {
        let task = try await prepare(from: entry)
        live.begin(audio: audio)
        #expect(await eventually { self.bench.router.sessions.last?.status != nil })
        await feed(to: seconds)
        return task
    }
    func feed(to seconds: Double) async {
        session.send(at: seconds / 2)
        try? await Task.sleep(for: .milliseconds(20))
        session.send(at: seconds)
        try? await Task.sleep(for: .milliseconds(20))
    }
    func press(_ button: String, on question: String) { fakes.prompts.answer = { $0.title == question ? Answer(button: button) : nil } }
    /// 录好一段并停下，结果窗已开。
    func finished() async throws -> VideoResult {
        let task = try await record()
        await session.stop()
        #expect(await task.value.isSuccess)
        return try #require(results.first)
    }
}
extension Result { var isSuccess: Bool { if case .success = self { true } else { false } } }
extension VideoResult {
    var headless: Headless? { window as? Headless }
    /// 键盘停得到的按钮，按看到的次序。
    var names: [String] { view?.stops.compactMap { ($0 as? NSButton)?.accessibilityLabel() } ?? [] }
}
extension Clip { func lasts(_ seconds: Double) -> Bool { abs(elapsed / .seconds(1) - seconds) < 0.01 } }   // 最后一帧总要占一点时间
extension NSView {
    /// 看得见的按钮的名称，按次序。
    var buttons: [NSButton] { ((self as? NSButton).map { [$0] } ?? []) + (isHidden ? [] : subviews.flatMap(\.buttons)) }
    var names: [String] { buttons.filter { !$0.isHidden }.compactMap { $0.accessibilityLabel().flatMap { $0.isEmpty ? nil : $0 } ?? $0.title } }
    var texts: [String] { ((self as? NSTextField).map { [$0.stringValue] } ?? []) + subviews.flatMap(\.texts) }
    func press(_ name: String) { buttons.first { ($0.accessibilityLabel() ?? "") == name || $0.title == name }!.performClick(nil) }
}
