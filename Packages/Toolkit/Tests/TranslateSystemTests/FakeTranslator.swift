import AppKit
import Contracts
import Synchronization
import Testing
import ToolkitTestSupport
import TranslateCommon
@testable import TranslateSystem
import TranslateTestSupport

/// 系统翻译的替身。装着哪些语言包、点了下载之后怎样，都由测试定。
final class FakeTranslator: SystemTranslator {
    enum Download: Sendable {
        case succeeds
        /// 用户在系统的下载框里取消，或下载失败。
        case fails(TranslationFailure)
        /// 关掉了下载框，语言包仍在后台装好了。
        case finishesBehind
    }
    struct Call: Equatable { var segments: [String], from: LanguageID, to: LanguageID, allowsDownload: Bool }
    struct State {
        var known: Set<LanguageID> = ["en", "ja", "ko", "fr", "zh-Hans", "zh-Hant"], installed: Set<LanguageID> = ["en", "zh-Hans"], detected: LanguageID? = "en"
        /// 两门都支持、但互相不能译的，与真系统一致。
        var unpaired: Set<Set<LanguageID>> = [["zh-Hans", "zh-Hant"]]
        var download = Download.succeeds, failure: TranslationFailure?
        /// 在翻译里停住；`ignoresCancel` 时取消也不返回。
        var gate: Gate?, ignoresCancel = false
        /// 翻译到一半语言包被删了。
        var losesPacks = false
        fileprivate(set) var calls: [Call] = [], detections = 0
    }
    private let state = Mutex(State())
    func set(_ change: (inout sending State) -> Void) { state.withLock { change(&$0) } }
    var calls: [Call] { state.withLock { $0.calls } }
    var detections: Int { state.withLock { $0.detections } }

    func supported() async -> [LanguageID] { state.withLock { Array($0.known) } }
    func status(from: LanguageID, to: LanguageID) async -> PackStatus {
        state.withLock { from == to || !$0.known.isSuperset(of: [from, to]) || $0.unpaired.contains([from, to]) ? .unsupported : $0.installed.isSuperset(of: [from, to]) ? .installed : .needsDownload }
    }
    func detect(_ text: String) async -> LanguageID? { state.withLock { $0.detections += 1; return $0.detected } }
    func translate(_ segments: [String], from: LanguageID, to: LanguageID, allowsDownload: Bool, on stage: any TranslationStage) async throws(TranslationFailure) -> [String] {
        let now = state.withLock { state in state.calls.append(Call(segments: segments, from: from, to: to, allowsDownload: allowsDownload)); return state }
        if let gate = now.gate {
            if now.ignoresCancel { await gate.wait() } else { while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }; throw .cancelled }
        }
        if allowsDownload {
            if case .fails(let failure) = now.download { throw failure }
            set { $0.installed.formUnion([from, to]) }
            if case .finishesBehind = now.download { throw .cancelled }
        }
        if now.losesPacks { set { $0.installed = [] }; throw .server(nil) }
        if let failure = now.failure { throw failure }
        return segments.map { "译\($0)" }
    }
}

/// 记下引擎借过几次窗口。
@MainActor final class CountingStage: TranslationStage {
    private(set) var mounts = 0, unmounts = 0, asides = 0, returns = 0
    var window: NSWindow? { nil }
    func mount(_ view: NSView) -> @MainActor () -> Void { mounts += 1; return { self.unmounts += 1 } }
    func stepAside() -> @MainActor () -> Void { asides += 1; return { self.returns += 1 } }
}
/// 收着一次翻译的全部事件。
@MainActor final class Log {
    private(set) var events: [TranslationEvent] = [], isOver = false
    let run: any TranslationRun
    init(_ run: any TranslationRun) {
        self.run = run
        Task { for await event in run.events { events.append(event) }; isOver = true }
    }
    func reaches(_ expected: TranslationEvent...) async -> Bool { await eventually { self.events == expected } }
}

/// 路由、运行时、引擎目录、系统翻译组件都是真的；系统框架是替身，另有一个外接引擎在场，用来证明没有动它。
@MainActor final class SystemDesk {
    let kit = TranslateBench(engines: [TranslateSystemComponent.self, FakeRemoteEngine.self]), translator = FakeTranslator(), stage = CountingStage()
    let component: TranslateSystemComponent
    init() throws {
        component = try #require(kit.bench.runtime.activate("translate.system").0 as? TranslateSystemComponent)
        component.system.translator = translator
        component.system.home = { "zh-Hans" }
    }
    func start(_ segments: [String] = ["one", "two"], from: LanguageID? = nil, to: LanguageID = "zh-Hans") throws -> Log {
        Log(try kit.directory.engine(for: .system).start(TranslationRequest(segments: segments, from: from, to: to, route: .system), on: stage))
    }
    static func output(_ segments: String..., from: LanguageID) -> TranslationEvent {
        .finished(TranslationOutput(text: segments.joined(separator: "\n"), segments: segments, from: from))
    }
}
