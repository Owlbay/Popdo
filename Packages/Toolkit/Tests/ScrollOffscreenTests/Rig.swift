import AppKit
@testable import CaptureScroll
import Contracts
import Foundation
import LiveCapture
import PluginRuntime
import Look
import Testing
import ToolkitTestSupport
import WorkBudget

/// 完成窗的替身：只记开了没有。
@MainActor final class Unshown: DonePresenting {
    private(set) var shows = 0, isClosed = false
    func show() { shows += 1 }
    func close() { isClosed = true }
}
/// 提示条的替身：记下现在说什么，按钮照正式的内容给。
@MainActor final class Hints: HintPresenting {
    let run: (ScrollCommand) -> Void
    private(set) var hint: ScrollHint?, log: [ScrollHint?] = [], canUndo = false, isClosed = false
    init(_ run: @escaping (ScrollCommand) -> Void) { self.run = run }
    func show(_ hint: ScrollHint?, canUndo: Bool) { if log.last != .some(hint) { log.append(hint) }; self.hint = hint; self.canUndo = canUndo }
    func close() { isClosed = true; hint = nil }
    func press(_ name: String) {
        guard let content = hint?.strip(canUndo: canUndo, run: run) else { Issue.record("没有提示条，按不了「\(name)」"); return }
        StatusStrip(content).press(name)
    }
}
@MainActor final class Handoff: ActionHandoff {
    let changes = ChangeSignal()
    var offers: [ActionDescriptor] = []
    /// 设了就停在交出去的那一刻。
    var gate: Gate?
    /// 对方没办成。
    var error: ActionError?
    private(set) var calls: [(action: ActionID, entry: EntryID, height: Int)] = []
    func actions(at entry: EntryID, for kind: Content.Kind, target: ScreenTarget?) -> [ActionDescriptor] { offers.filter { $0.entries.contains(entry) && $0.accepts.contains(kind) } }
    func perform(_ action: ActionID, at entry: EntryID, input: Content, version: ContentVersion?, target: ScreenTarget?) async throws(ActionError) -> Content {
        if case .image(let image) = input { calls.append((action, entry, image.height)) }
        await gate?.wait()
        if let error { throw error }
        return .empty
    }
}

/// 长截图组件接上全部替身：采集、询问、文件、剪贴板都是假的，拼接、编码与写盘是真的。
@MainActor final class Rig {
    let bench: Bench, live: FakeLiveCapture, fakes: HostFakes, handoff = Handoff(), work: (center: WorkCenter, pressure: FakePressure), page: Page
    let id: ComponentID = "capture.scroll"
    private var time = 0.0
    static let page = Page(content: Page.numbered(), header: Page.lines(["构建 318"], background: 0xFFE6_E6E6), footer: Page.lines(["状态栏"], background: 0xFFCC_CCCC))
    static let region = ScreenTarget.region(CGRect(x: 0, y: 0, width: 360, height: 600), on: .init(id: 9999, uuid: "TEST", pixelWidth: 800, pixelHeight: 800, scale: 1))

    init(_ page: Page = Rig.page, leftover: Bool = false) throws {
        ScrollRun.makeHints = { Hints($1) }
        LongResult.makeWindow = { _, _ in Unshown() }
        self.page = page
        bench = Bench([PluginManifest(id: "capture", title: "截图", components: [ScrollComponent.manifest])], types: [ScrollComponent.self], grace: .seconds(5))
        live = bench.addLiveCapture()
        live.firstFrame = page.frame(at: 0).buffer
        fakes = bench.addHostServices()
        work = bench.addWorkload()
        bench.capabilities.register(.handoff) { [handoff] _ in handoff }
        if leftover { try Data("旧".utf8).write(to: try fakes.folders.make(.cache, for: id).appending(path: "上次留下的.png")) }
        try bench.runtime.enable([id])
    }
    var component: ScrollComponent? { bench.instance(ScrollComponent.self) }
    private var lastRun: ScrollRun?
    /// 正在截的，或刚结束的那一次。
    var run: ScrollRun { lastRun = component?.run ?? lastRun; return lastRun! }
    var hints: Hints { run.hints as! Hints }
    var session: FakeLiveSession { live.session! }
    var results: [LongResult] { component?.results ?? [] }
    var asked: [String] { fakes.prompts.asked.map(\.title) }
    var hint: ScrollHint? { run.hint }
    var side: SidePreview { session.attached!.view as! SidePreview }
    /// 暂存目录里剩什么。
    var leftovers: [String] { fakes.folders.existing(.cache, of: id).flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? [] }
    /// 用户选的文件夹里有什么，含没收拾掉的半成品。
    var saved: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: fakes.files.folder.path)) ?? []).sorted() }

    func prepare(from entry: EntryID = .menu, target: ScreenTarget? = Rig.region) async throws -> Task<Result<Content, ActionError>, Never> {
        let count = live.plans.count, task = try bench.router.start(Invocation(action: ScrollComponent.start, source: entry, target: target))
        #expect(await eventually { self.live.plans.count > count })
        return task
    }
    /// 准备好就开始，首帧已经画进预览。
    func begin() async throws -> Task<Result<Content, ActionError>, Never> {
        let task = try await prepare()
        live.begin()
        #expect(await soon { self.component?.run?.height == self.page.viewport && self.live.session?.attached != nil })
        return task
    }
    /// 滚到这里停住。
    func scroll(to row: Int, on page: Page? = nil) {
        time += 0.1
        session.send((page ?? self.page).frame(at: row).buffer, at: time)
        session.send(at: time, status: .idle)
    }
    /// 滚到这里停住，等它接上。
    func grow(to row: Int) async {
        scroll(to: row)
        let height = page.whole(to: row).count
        #expect(await soon { self.run.height == height && self.hint == nil })
    }
    func press(_ button: String, on question: String) { fakes.prompts.answer = { $0.title == question ? Answer(button: button) : nil } }
    /// 拼到 `row` 并完成，完成窗已开。
    func finished(to row: Int = 400) async throws -> LongResult {
        let count = results.count, task = try await begin()
        for next in Array(stride(from: 300, to: row, by: 300)) + [row] { await grow(to: next) }
        side.buttons.last?.performClick(nil)   // 按位置找「完成」：英文界面下名字不同
        #expect(await task.value.isSuccess)
        #expect(results.count == count + 1)
        return try #require(results.last)
    }
    func pixels(_ picture: LongPicture) throws -> Page.Rows { try picture.parts.flatMap { Page.read(try picture.thumbnail($0, width: picture.width)) } }
    /// 预览上画的就是滚到 `row` 时应有的成图末尾：差得很小，而且比错开一行字的都小。
    func previewShows(_ row: Int) -> Bool {
        let error = previewError(row)
        return error < 6 && [row - 24, row + 24].allSatisfy { $0 < 0 || error < previewError($0) * 0.9 }
    }
    /// 亮度平均差，0 到 255。黄框、接缝与边上的不比。
    private func previewError(_ row: Int) -> Double {
        _ = Offscreen.host(side, width: 180)
        let shown = Page.read(Offscreen.image(of: side.picture, scale: 2)), whole = page.whole(to: row), width = shown[0].count
        let context = CGContext(data: nil, width: width, height: shown.count, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: PageFormat.bitmap)!
        context.interpolationQuality = .high
        context.draw(Page.image(whole), in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(whole.count * width) / CGFloat(Page.width)))
        let expected = Page.read(context.makeImage()!), frame = shown.count - page.viewport * width / Page.width
        var sum = 0, count = 0
        for (y, (a, b)) in zip(shown, expected).enumerated() where y > 8 && y < shown.count - 8 && abs(y - frame) > 8 {
            for x in 8..<width - 30 { sum += abs(Int(a[x] >> 8 & 255) - Int(b[x] >> 8 & 255)); count += 1 }
        }
        return Double(sum) / Double(count)
    }
    /// 停用，核对什么都没留下。
    func close(_ decision: UnsavedDecision = .discard) async {
        bench.answer(decision)
        try? await bench.runtime.disable([id])
        #expect(await soon { self.bench.ledger.entries().isEmpty })
        #expect(leftovers.isEmpty && live.occupancy == nil)
    }
}
extension Result { var isSuccess: Bool { if case .success = self { true } else { false } }; var error: Failure? { if case .failure(let error) = self { error } else { nil } } }
extension NSView {
    var buttons: [NSButton] { ((self as? NSButton).map { [$0] } ?? []) + (isHidden ? [] : subviews.flatMap(\.buttons)) }
    var names: [String] { buttons.filter { !$0.isHidden }.compactMap { $0.accessibilityLabel().flatMap { $0.isEmpty ? nil : $0 } ?? $0.title } }
    var texts: [String] { isHidden ? [] : ((self as? NSTextField).map { [$0.stringValue] } ?? []) + subviews.flatMap(\.texts) }
    func press(_ name: String, line: Int = #line) {
        guard let button = buttons.first(where: { ($0.accessibilityLabel() ?? "") == name || $0.title == name }) else { Issue.record("第 \(line) 行：没有「\(name)」，只有 \(names)"); return }
        button.performClick(nil)
    }
}
/// 等得久一点：真的在比对与编码。
@MainActor func soon(_ condition: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<2000 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
    return condition()
}
