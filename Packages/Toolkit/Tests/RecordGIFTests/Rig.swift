import AppKit
import Contracts
import Foundation
import LiveCapture
@testable import RecordCommon
@testable import RecordGIF
import Testing
import ToolkitTestSupport

/// 动图窗的替身：只记开了没有。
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
    private(set) var calls: [(action: ActionID, entry: EntryID, target: ScreenTarget?)] = []
    var answer: () async -> ActionError? = { nil }
    func actions(at entry: EntryID, for kind: Content.Kind, target: ScreenTarget?) -> [ActionDescriptor] { (offers[entry] ?? []).filter { $0.accepts.contains(kind) } }
    func perform(_ action: ActionID, at entry: EntryID, input: Content, version: ContentVersion?, target: ScreenTarget?) async throws(ActionError) -> Content {
        calls.append((action, entry, target))
        if let error = await answer() { throw error }
        return .empty
    }
}

/// 动图组件接上全部替身：采集、询问、文件、目录、交接都是假的，编码、读视频与写盘是真的。没有录屏组件。
@MainActor final class Rig {
    let bench: Bench, live: FakeLiveCapture, fakes: HostFakes, handoff = Handoff(), pressure: FakePressure
    let id: ComponentID = "record.gif"
    /// 用户自己的视频放在这里。
    let desk = FileManager.default.temporaryDirectory.appending(path: "GIFDesk-\(UUID().uuidString)")
    init() throws {
        GIFResult.makeWindow = { view, _ in Headless(view) }
        GIFControl.present = { _, _ in }
        bench = Bench([PluginManifest(id: "record", title: "录制", components: [RecordGIF.manifest])], types: [RecordGIF.self], grace: .seconds(3))   // 真的编码与封装，机器忙时 200 毫秒收不完
        live = bench.addLiveCapture()
        fakes = bench.addHostServices()
        pressure = bench.addWorkload().pressure
        bench.capabilities.register(.handoff) { [handoff] _ in handoff }
        try bench.runtime.enable([id])
    }
    deinit { try? FileManager.default.removeItem(at: desk) }
    var component: RecordGIF { bench.instance(RecordGIF.self)! }
    var session: FakeLiveSession { live.session! }
    var results: [GIFResult] { bench.instance(RecordGIF.self)?.results ?? [] }
    var asked: [String] { fakes.prompts.asked.map(\.title) }
    var bar: RecordBar { session.attached!.view as! RecordBar }
    /// 暂存目录里有几段。
    var clips: [String] { fakes.folders.existing(.cache, of: id).flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? [] }
    /// 用户选的文件夹里有什么，含没收拾掉的半成品。
    var saved: [String] { (try? FileManager.default.contentsOfDirectory(atPath: fakes.files.folder.path)) ?? [] }

    func prepare(from entry: EntryID = .menu, target: ScreenTarget? = nil) async throws -> Task<Result<Content, ActionError>, Never> {
        let count = live.plans.count, task = try bench.router.start(Invocation(action: RecordGIF.start, source: entry, target: target))
        #expect(await eventually { self.live.plans.count > count })
        return task
    }
    /// 准备好就开始，录到 `seconds`。
    func record(_ seconds: Double = 1) async throws -> Task<Result<Content, ActionError>, Never> {
        let task = try await prepare()
        live.begin()
        #expect(await eventually { self.bench.router.sessions.last?.status != nil })
        for time in [seconds / 2, seconds] { session.send(at: time); try? await Task.sleep(for: .milliseconds(20)) }
        return task
    }
    func press(_ button: String, on question: String) { fakes.prompts.answer = { $0.title == question ? Answer(button: button) : nil } }
    /// 录好一段并停下，动图窗已开。
    func finished(_ seconds: Double = 1) async throws -> GIFResult {
        let count = results.count, task = try await record(seconds)
        await session.stop()
        #expect(await task.value.isSuccess)
        #expect(results.count == count + 1)
        return try #require(results.last)
    }
    /// 用户桌面上的一段视频。
    func movie(_ name: String = "演示.mp4", _ size: (Int, Int) = (120, 80), seconds: Double = 2) async throws -> URL {
        let url = desk.appending(path: name)
        try await Material.video(size, at: stride(from: 0, to: seconds, by: 0.1).map { $0 }, end: seconds, to: url)
        return url
    }
    /// 录屏结果窗交来的。这里的路由还没有 `.resultPanel` 这个入口面，借同样要带着内容的外部入口走真实的受理。
    func hand(_ url: URL) async throws -> Result<Content, ActionError> {
        try await bench.router.start(Invocation(action: RecordGIF.convert, source: .intake, input: .video(FileRef(url, grant: .ownExport)))).value
    }
    /// 从外面拖进来。
    func drop(_ url: URL) async throws -> Result<Content, ActionError> {
        try await bench.router.start(Invocation(action: RecordGIF.convert, source: .intake, input: .file(FileRef(url, grant: .drop)))).value
    }
}
extension Result { var isSuccess: Bool { if case .success = self { true } else { false } }; var error: Failure? { if case .failure(let error) = self { error } else { nil } } }
extension GIFResult {
    var headless: Headless? { window as? Headless }
    /// 键盘停得到的按钮，按看到的次序。取段条没有名字。
    var names: [String] { view?.stops.compactMap { ($0 as? NSButton)?.accessibilityLabel() } ?? [] }
    /// 预估已经出来。
    func estimated() async -> Bool { for _ in 0..<300 { if panel?.size.hasPrefix("约 ") == true { return true }; try? await Task.sleep(for: .milliseconds(20)) }; return false }
}
extension NSView {
    var buttons: [NSButton] { ((self as? NSButton).map { [$0] } ?? []) + (isHidden ? [] : subviews.flatMap(\.buttons)) }
    var names: [String] { buttons.filter { !$0.isHidden }.compactMap { $0.accessibilityLabel().flatMap { $0.isEmpty ? nil : $0 } ?? $0.title } }
    var texts: [String] { isHidden ? [] : ((self as? NSTextField).map { [$0.stringValue] } ?? []) + subviews.flatMap(\.texts) }
    func press(_ name: String) { buttons.first { ($0.accessibilityLabel() ?? "") == name || $0.title == name }!.performClick(nil) }
}
/// 等得久一点：真的在编码。
@MainActor func soon(_ condition: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<1000 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
    return condition()
}
