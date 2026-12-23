import Contracts
import Foundation
import Testing
import ToolkitTestSupport

/// 测试用组件：一个一次性动作、一个等闸门放行的持续动作。
@MainActor private final class Sample: Component {
    static var created = 0
    nonisolated static let manifest = ComponentManifest(id: "sample.main", title: "样例", summary: "只用于测试", enabledByDefault: false, actions: [
        ActionDescriptor(id: "sample.keep", title: "收下图像", aliases: ["存图"], accepts: [.image], produces: [.empty],
                         entries: [.selectionToolbar], requires: [Capability.clipboard.id], effects: [.writesClipboard]),
        ActionDescriptor(id: "sample.run", title: "持续动作", produces: [.text], onRepeat: .reveal, controls: [.finish]),
        .fixedKey("sample.key", "完成", in: .selection, KeyCombo(36)),
    ], optional: [Capability.curtain.id], permissions: [.screenCapture: "测试"], settingsVersion: 2)

    private let owner: Owner, clipboard: any Clipboard
    private(set) var kept: ImageRef?
    private var running: [InvocationID: CheckedContinuation<Void, Never>] = [:]
    init(context: ComponentContext) throws(ActionError) {
        owner = context.owner
        clipboard = try context.service(.clipboard)
        Self.created += 1
    }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch (call.action, call.input) {
        case ("sample.keep", .image(let image)):
            kept = image
            try await clipboard.write(call.input)
            return .empty
        case ("sample.run", _):
            call.report(SessionStatus("进行中", fraction: 0.5))
            await withCheckedContinuation { running[call.id] = $0 }
            return .text("完成")
        default: throw .notAccepted
        }
    }
    func control(_ control: SessionControl, session: InvocationID) { if control == .finish { running.removeValue(forKey: session)?.resume() } }
    func shutdown() async throws(ActionError) { kept?.release(); kept = nil }
}

@MainActor @Suite(.serialized) struct 组件契约 {
    let ledger = Ledger(), clipboard = FakeClipboard()
    private func make(_ owner: Owner, clipboard hasClipboard: Bool = true) throws(ActionError) -> Sample {
        try Sample(context: ComponentContext(owner: owner) { [clipboard] in $0 == Capability.clipboard.id && hasClipboard ? clipboard : nil })
    }

    @Test func 只读清单即可发现动作_单组件与多组件插件同一格式() {
        Sample.created = 0
        let other = ComponentManifest(id: "sample.other", title: "其他", enabledByDefault: true, actions: [ActionDescriptor(id: "other.go", title: "执行")])
        let one = PluginManifest(id: "one", title: "单组件", components: [Sample.manifest])
        let two = PluginManifest(id: "two", title: "两组件", order: 1, components: [other,
            ComponentManifest(id: "sample.third", title: "第三", enabledByDefault: false, actions: [ActionDescriptor(id: "third.go", title: "执行")])])
        let catalog = Catalog(host: FakeHostComponent.manifest, plugins: [one, two])
        #expect(catalog.plugins.map(\.id) == ["two", "one"] && catalog.plugins.map(\.components.count) == [2, 1] && catalog.conflicts.isEmpty)
        #expect(catalog.owner(of: "third.go") == "sample.third" && catalog.plugin(of: "sample.third") == "two" && catalog.plugin(of: .host) == nil)
        #expect(catalog.component("sample.main")?.declaredCapabilities == [Capability.clipboard.id, Capability.curtain.id])
        let keep = catalog.action("sample.keep")
        #expect(keep?.accepts == [.image] && keep?.entries == [.selectionToolbar] && keep?.effects == [.writesClipboard])
        let key = catalog.action("sample.key")
        #expect(key?.entries.isEmpty == true && key?.scope == .selection && key?.suggestedKey == KeyCombo(36))
        #expect(Sample.created == 0)
    }

    @Test func 测试动作走完一次交接_来源释放后接收方仍可用() async throws {
        let source = Owner(component: "source", ledger: ledger), owner = Owner(component: "sample.main", ledger: ledger)
        let component = try make(owner), image = try ImageRef(copying: TestImage.make(), scale: 2, owner: source)
        let input = try Content.image(image).transferred(to: owner)
        #expect(try await component.perform(Invocation(action: "sample.keep", source: .selectionToolbar, input: input)).kind == .empty)
        image.release(); source.revoke()
        #expect(ledger.entries(of: "source").isEmpty && ledger.entries(of: "sample.main").count == 1)
        #expect(try component.kept?.cgImage().width == 200 && clipboard.writes == [.image])
        try await component.shutdown()
        #expect(ledger.entries().isEmpty)
    }

    @Test func 持续动作按编号结束_旧编号无效() async throws {
        let component = try make(Owner(component: "sample.main", ledger: ledger))
        var call = Invocation(action: "sample.run", source: .menu), reports: [SessionStatus] = []
        call.report = { reports.append($0) }
        let work = Task { [call] in try await component.perform(call) }
        #expect(await eventually { reports == [SessionStatus("进行中", fraction: 0.5)] })
        component.control(.finish, session: InvocationID())
        component.control(.pause, session: call.id)
        #expect(!work.isCancelled && reports.count == 1)
        component.control(.finish, session: call.id)
        guard case .text("完成") = try await work.value else { Issue.record("应返回唯一终态"); return }
    }

    @Test func 不报保持的状态_未保存项的说明与位置都可以不填() async throws {
        #expect(try make(Owner(component: "sample.main", ledger: ledger)).holdings.isEmpty)
        let source = ContentSource(), plain = UnsavedItem(id: source.current, title: "画布") { () async throws(ActionError) in }
        #expect(plain.detail == nil && plain.thumbnail == nil && plain.savedLocation() == nil)
        // 位置在保存之后才有，手里这份值不会变，要再问一次。
        final class Place { var url: URL? }
        let place = Place(), file = URL(filePath: "/tmp/画布.png")
        let item = UnsavedItem(id: source.current, title: "画布", save: { () async throws(ActionError) in place.url = file },
                               detail: "编辑中", thumbnail: TestImage.make(), savedLocation: { place.url })
        #expect(item.detail == "编辑中" && item.thumbnail?.width == TestImage.make().width && item.savedLocation() == nil)
        try await item.save()
        #expect(item.savedLocation() == file)
    }

    @Test func 权限实现没报是否问过时当作没问过() {
        final class Plain: PermissionAccess {
            func isGranted(_ permission: Permission) -> Bool { false }
            func request(_ permission: Permission, reason: String) async -> Bool { false }
            func openSettings(_ permission: Permission) {}
        }
        #expect(Permission.allCases.allSatisfy { !Plain().wasAsked($0) })
    }

    @Test func 缺少能力或已停用时领不到服务() throws {
        let owner = Owner(component: "sample.main", ledger: ledger)
        #expect(throws: ActionError.missing("host.clipboard")) { try make(owner, clipboard: false) }
        owner.revoke()
        #expect(throws: ActionError.disabled("sample.main")) { try make(owner) }
        #expect(throws: ActionError.disabled("sample.main")) { try ImageRef(copying: TestImage.make(), scale: 1, owner: owner) }
    }
}
