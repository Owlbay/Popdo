import CapabilityAccess
import Contracts
import Foundation
import Testing
import ToolkitTestSupport

/// 测试用的选区服务接口，正式的在 T10。
@MainActor private protocol RegionPicker: AnyObject { func pick() async throws(ActionError) -> String }
extension Capability where Service == any RegionPicker { fileprivate static var picker: Self { Self("test.picker") } }
@MainActor private final class FixedPicker: RegionPicker {
    let text: String
    private(set) var picks = 0
    init(_ text: String) { self.text = text }
    func pick() async throws(ActionError) -> String { picks += 1; return text }
}

/// 取字：没有内容就框选，带着文字来就直接用。它不知道自己从哪个入口被叫起。
@MainActor private final class Reader: Component {
    static var created = 0, undeclared: ActionError?
    nonisolated static let manifest = ComponentManifest(id: "test.reader", title: "取字", enabledByDefault: true, actions: [
        ActionDescriptor(id: "reader.grab", title: "取字", accepts: [.empty, .text], produces: [.text],
                         entries: [.menu, .search, .service, "test.drop"], requires: [Capability.picker.id]),
    ] + forbidden.map {   // 清单误把外部入口写进去的动作
        ActionDescriptor(id: ActionID("reader.\($0)"), title: "越权", accepts: [.empty, .text], entries: [.menu, .service, .intake, "test.drop"], effects: [$0])
    })
    nonisolated static let forbidden: [ActionDescriptor.Effect] =
        [.readsClipboard, .capturesScreen, .recordsAudio, .controlsOtherApp, .startsLiveCapture, .sendsNetwork, .writesFile]
    private let picker: any RegionPicker
    init(context: ComponentContext) throws(ActionError) {
        Self.created += 1
        picker = try context.service(.picker)
        do throws(ActionError) { _ = try context.service(.clipboard) } catch { Self.undeclared = error }
    }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        if case .text(let text) = call.input { .text("读到：\(text)") } else { .text("读到：\(try await picker.pick())") }
    }
    func shutdown() async throws(ActionError) {}
}

/// 两个入口适配器：各自只认得自己的手势，把它变成一次调用。
@MainActor private struct TestButton {
    let center: any CommandCenter
    func click() async throws(ActionError) -> Content { try await center.start(Invocation(action: "reader.grab", source: .menu)).value.get() }
}
@MainActor private struct TestDropZone {
    let center: any CommandCenter
    nonisolated static let entry: EntryID = "test.drop"
    func offers(_ text: String) -> [ActionID] { center.actions(for: .text, target: nil, from: Self.entry).map(\.id) }
    func drop(_ text: String, on action: ActionID = "reader.grab") async throws(ActionError) -> Content {
        try await center.start(Invocation(action: action, source: Self.entry, input: .text(text))).value.get()
    }
}

/// 按入口分开答的，和只会一种答案的旧写法。
@MainActor private final class Picky: Component {
    static var refused: Set<EntryID> = [], asked: [EntryID] = []
    nonisolated static let manifest = ComponentManifest(id: "test.picky", title: "挑入口", enabledByDefault: true, actions: [
        ActionDescriptor(id: "picky.go", title: "执行", entries: [.menu, .search, .hotkey, .resultPanel]), ActionDescriptor(id: "picky.hide", title: "隐藏", entries: [.menu, .hotkey], role: .whileLive),
    ])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func availability(of action: ActionID, from entry: EntryID) -> ActionError? { Self.asked.append(entry); return Self.refused.contains(entry) ? .notAccepted : nil }
    func shutdown() async throws(ActionError) {}
}
@MainActor private final class Plain: Component {
    nonisolated static let manifest = ComponentManifest(id: "test.plain", title: "旧写法", enabledByDefault: true, actions: [ActionDescriptor(id: "plain.go", title: "执行"), ActionDescriptor(id: "plain.other", title: "另一个")])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func availability(of action: ActionID) -> ActionError? { action == "plain.go" ? .stale : nil }
    func shutdown() async throws(ActionError) {}
}

@MainActor @Suite(.serialized) struct 按入口回答 {
    init() { Picky.refused = []; Picky.asked = [] }

    @Test func 各入口用自己的名义问_拦一个不牵连别的() async throws {
        let bench = RouterBench(Picky.self), handoff = bench.router.handoff(for: Owner(component: "test.other", ledger: bench.ledger))
        Picky.refused = [.hotkey]
        #expect(bench.router.availability(of: "picky.go", from: .hotkey) == nil && Picky.asked.isEmpty)   // 没有实例时不问，也不为它创建
        _ = try await bench.run("picky.go")
        for refused in [EntryID.hotkey, .menu, .search, .resultPanel] {
            Picky.refused = [refused]; Picky.asked = []
            for entry in [EntryID.menu, .search, .hotkey] {
                #expect(bench.router.availability(of: "picky.go", from: entry) == (entry == refused ? .notAccepted : nil), "\(refused) \(entry)")
                #expect(bench.router.actions(for: .empty, from: entry).contains { $0.id == "picky.go" } == (entry != refused), "\(refused) \(entry)")
            }
            #expect(handoff.actions(at: .resultPanel, for: .empty, target: nil).map(\.id) == (refused == .resultPanel ? [] : ["picky.go"]))
            #expect(Set(Picky.asked) == [.menu, .search, .hotkey, .resultPanel])
        }
        Picky.refused = [.hotkey]
        #expect(bench.router.availability(of: "picky.hide", from: .hotkey) == .notAccepted && bench.router.availability(of: "picky.hide", from: .menu) == nil)
        #expect(throws: ActionError.notAccepted) { try bench.router.start(Invocation(action: "picky.go", source: .hotkey)) }
        _ = try await bench.run("picky.go", from: .search)
    }
    @Test func 不写新问法的组件答案照旧() async throws {
        let bench = RouterBench(Plain.self)
        _ = try await bench.run("plain.other")
        for entry in [EntryID.menu, .search, .hotkey] {
            #expect(bench.router.availability(of: "plain.go", from: entry) == .stale && bench.router.availability(of: "plain.other", from: entry) == nil, "\(entry)")
        }
    }
}

@MainActor @Suite(.serialized) struct 入口与能力 {
    let bench = RouterBench(Reader.self), events = FakeSystemEvents()
    private let first = FixedPicker("甲")
    init() {
        Reader.created = 0; Reader.undeclared = nil
        bench.capabilities.register(.picker) { [first] _ in first }
    }

    @Test func 两个入口执行同一动作_换掉选区服务不改业务() async throws {
        let button = TestButton(center: bench.router), zone = TestDropZone(center: bench.router)
        #expect(try await button.click() == .text("读到：甲"))
        #expect(try await zone.drop("拖来的") == .text("读到：拖来的") && first.picks == 1)
        let second = FixedPicker("乙")
        bench.capabilities.register(.picker) { _ in second }
        bench.host.disable("test.reader"); bench.host.enable("test.reader")
        #expect(try await button.click() == .text("读到：乙") && first.picks == 1 && second.picks == 1)
    }

    @Test func 登记_查询与空闲都不创建实例_不领取服务_不开始监听() async throws {
        var made: [String] = []
        bench.capabilities.register(.picker) { [first] _ in made.append("picker"); return first }
        bench.capabilities.register(.clipboard) { _ in made.append("clipboard"); return FakeClipboard() }
        bench.capabilities.register(.systemEvents) { [events] _ in made.append("events"); return events }
        for entry in [EntryID.menu, .search, .hotkey, .service, TestDropZone.entry] {
            for kind in Content.Kind.allCases { _ = bench.router.actions(for: kind, from: entry) }
        }
        #expect(Reader.created == 0 && made.isEmpty && events.observerCount == 0 && bench.router.sessions.isEmpty)
        // 首次执行才创建，而且只领到清单里声明过的那一项。
        _ = try await bench.run("reader.grab"); _ = try await bench.run("reader.grab")
        #expect(Reader.created == 1 && made == ["picker"] && events.observerCount == 0)
        #expect(Reader.undeclared == .missing(Capability.clipboard.id))
    }

    @Test func 缺少服务或服务占用时各入口给出同一原因() {
        let empty = RouterBench(Reader.self)
        for entry in [EntryID.menu, .search] { #expect(empty.router.availability(of: "reader.grab", from: entry) == .missing("test.picker")) }
        var occupied: ActionError? = .busy("test.other", nil)
        bench.capabilities.register(.picker, status: { occupied }) { [first] _ in first }
        for entry in [EntryID.menu, .search] { #expect(bench.router.availability(of: "reader.grab", from: entry) == .busy("test.other", nil)) }
        occupied = nil
        #expect(bench.router.availability(of: "reader.grab", from: .menu) == nil && Reader.created == 0)
    }

    @Test(arguments: [EntryID.service, .intake, TestDropZone.entry]) func 外部入口点名越权动作_没有任何副作用(_ entry: EntryID) {
        for effect in Reader.forbidden {
            let action = ActionID("reader.\(effect)")
            #expect(bench.router.availability(of: action, from: entry) == .notAccepted)
            #expect(throws: ActionError.notAccepted) { try bench.router.start(Invocation(action: action, source: entry, input: .text("字"))) }
            #expect(bench.router.availability(of: action, from: .menu) == nil)   // 自己的菜单不受影响
        }
        #expect(Reader.created == 0 && bench.router.sessions.isEmpty)
    }

    @Test func 命令文本与路径字符串只当作内容() async throws {
        let zone = TestDropZone(center: bench.router)
        for text in ["reader.capturesScreen", "host.settings", "/etc/passwd", "file:///etc/passwd", "停止录制"] {
            #expect(zone.offers(text) == ["reader.grab"])
            #expect(try await zone.drop(text) == .text("读到：\(text)"))
        }
        await #expect(throws: ActionError.notAccepted) { try await zone.drop("字", on: "host.settings") }
        await #expect(throws: ActionError.notAccepted) { try await zone.drop("字", on: "没有这个") }
        #expect(first.picks == 0)
    }

    @Test func 外部入口不能空手触发_系统服务只收文字与单个文件() {
        for entry in [EntryID.service, .intake, TestDropZone.entry] {
            #expect(throws: ActionError.notAccepted) { try bench.router.start(Invocation(action: "reader.grab", source: entry)) }
        }
        let any = RouterBench(Omnivore.self)
        func kinds(_ entry: EntryID) -> Set<Content.Kind> { Set(Content.Kind.allCases.filter { any.router.availability(of: "omni.go", kind: $0, from: entry) == nil }) }
        #expect(kinds(.service) == [.text, .image, .file, .video] && kinds(.intake) == Set(Content.Kind.allCases).subtracting([.empty]))
        for entry in [EntryID.service, .intake] { #expect(any.router.availability(of: "omni.image", from: entry) == nil && any.router.availability(of: "omni.lines", from: entry) == (entry == .service ? .notAccepted : nil)) }
    }

    /// 放宽的只是能带什么，副作用一种也没放开：清单误写了 `.service` 照样进不来。
    @Test(arguments: [ActionDescriptor.Effect.readsClipboard, .capturesScreen, .recordsAudio, .controlsOtherApp, .startsLiveCapture, .sendsNetwork, .writesFile])
    func 系统服务带着图片_文件_视频_点名越权动作一律不收(_ effect: ActionDescriptor.Effect) throws {
        let any = RouterBench(Omnivore.self), action = ActionID("omni.\(effect)"), file = FileRef(URL(filePath: "/dev/null/登录报错.png"), grant: .service)
        let image = try ImageRef(copying: TestImage.make(), scale: 1, owner: any.ledger.host)
        defer { image.release() }
        try #require(any.router.catalog.action(action)?.effects == [effect])
        for input in [Content.text("字"), .image(image), .file(file), .video(file)] {
            #expect(any.router.availability(of: action, kind: input.kind, from: .service) == .notAccepted, "\(input.kind)")
            #expect(throws: ActionError.notAccepted) { try any.router.start(Invocation(action: action, source: .service, input: input)) }
            #expect(any.router.availability(of: "omni.go", kind: input.kind, from: .service) == nil, "\(input.kind)")   // 拦下它的是副作用，不是内容
        }
        #expect(any.instance(Omnivore.self) == nil && any.router.sessions.isEmpty)
    }
}

@MainActor private final class Omnivore: Component {
    nonisolated static let manifest = ComponentManifest(id: "test.omni", title: "什么都收", enabledByDefault: true, actions: [
        ActionDescriptor(id: "omni.go", title: "执行", accepts: Set(Content.Kind.allCases), entries: [.service, .intake]),
        ActionDescriptor(id: "omni.image", title: "只收图", accepts: [.image], entries: [.service, .intake]),
        ActionDescriptor(id: "omni.lines", title: "只收识别行", accepts: [.lines], entries: [.service, .intake]),
    ] + Reader.forbidden.map { ActionDescriptor(id: ActionID("omni.\($0)"), title: "越权", accepts: Set(Content.Kind.allCases), entries: [.service], effects: [$0]) })
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}
