import Contracts
import ExternalRequests
import Foundation
import OCRCommon
@testable import OCRExternal
import OCRTestSupport
@testable import OCRVision
import Providers
import Testing
import ToolkitTestSupport

/// 收识别行的翻译，自己也要确认：照 T28 的次序，先问再发。
@MainActor private final class Translator: Component {
    nonisolated static let manifest = ComponentManifest(id: "translate.demo", title: "翻译", enabledByDefault: true, actions: [
        ActionDescriptor(id: "translate.text", title: "翻译", accepts: [.lines], followsSource: true, entries: [.resultPanel]),
    ], optional: [Capability.external.id, Capability.providers.id])
    static var received: [[TextLine]] = [], versions: [ContentVersion?] = [], service: ServiceID = ""
    private let external: ExternalClient
    init(context: ComponentContext) throws(ActionError) { external = try context.service(.external) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        guard case .lines(let lines) = call.input else { throw .notAccepted }
        Self.received.append(lines); Self.versions.append(call.version)
        let request = ExternalCall(ChatCompletions(), input: .init(instruction: "译", content: .text(lines.map(\.text).joined(separator: "\n"))), service: Self.service, following: call.version)
        do throws(ExternalError) {
            guard case .approved(let approval) = try await external.confirm(request) else { throw .cancelled }
            _ = try await external.send(request, approval: approval)
        } catch { throw error.actionError(service: "翻译", purpose: .translate) }
        return .empty
    }
    func shutdown() async throws(ActionError) {}
}

/// 真的 OCR 组件、校对模型、外接引擎、服务配置与发送边界拼在一起；窗口不显示，系统识别、网络与确认框是替身。
@MainActor @Suite(.serialized) final class 外接识字全程 {
    private let system = FakeOcrEngine(), transport = FakeTransport(), reviewer = FakeReviewer(), clipboard = TextClipboard(), bench: Bench, providers: ProviderCenter, source = ContentSource()
    private var tested = 0, asked = 0

    init() async throws {
        system.result = .success(.of(["系统认的"]))
        WholeOcr.engine = system
        bench = Bench([PluginManifest(id: "ocr", title: "OCR", components: [WholeOcr.manifest]), PluginManifest(id: "translate", title: "翻译", components: [Translator.manifest])],
                      types: [WholeOcr.self, Translator.self], grace: .seconds(3))
        bench.addHostServices()
        _ = bench.addWorkload()
        providers = bench.addProviders(.chatVision, .paddleOCR, .chatTranslation, transport: transport, reviewer: reviewer)
        bench.capabilities.register(.clipboard) { [clipboard] in clipboard.owner = $0; return clipboard }
        bench.capabilities.register(.handoff) { [unowned router = bench.router] in router.handoff(for: $0) }
        bench.capabilities.register(.ocrEngines) { [unowned capabilities = bench.capabilities] owner in
            ExternalEngines(context: capabilities.context(for: owner, manifest: ComponentManifest(id: owner.component, title: "", enabledByDefault: true, actions: [], optional: ExternalEngines.needs)))
        }
        Translator.received = []; Translator.versions = []
        try providers.setPreferred(try await add("视觉模型", for: .ocr), for: .ocr)
        Translator.service = try await add("云翻译", for: .translate)
        tested = transport.requests.count; asked = reviewer.asked.count
        answer("Login failed\nPermission denied")
    }
    private func answer(_ text: String) {
        transport.script = .init(text: #"{"choices":[{"message":{"content":\#(String(decoding: try! JSONEncoder().encode(text), as: UTF8.self))},"finish_reason":"stop"}]}"#)
    }
    private func add(_ name: String, for purpose: ServicePurpose) async throws -> ServiceID {
        var draft = ProviderDraft(.model, for: purpose)
        draft.values = [.name: name, .address: "https://\(purpose.rawValue).example.invalid/v1", .model: "demo"]
        answer("TAP 2468")
        draft.test = await providers.test(draft)
        return try await providers.save(draft)
    }
    /// 各主机收到的业务请求数。
    private var sent: [String] { transport.requests.dropFirst(tested).compactMap { $0.url?.host() } }
    private var titles: [String] { reviewer.asked.dropFirst(asked).map(\.title) }
    private var ocr: OcrComponent? { bench.instance(WholeOcr.self)?.real }
    private func give(_ image: ImageRef? = nil) async throws -> ReviewModel {
        let given = try image ?? ImageRef(copying: TestImage.make(), scale: 1, owner: bench.ledger.host)
        defer { given.release() }
        try await bench.run(OcrID.recognize, from: .editorToolbar, input: .image(given), version: source.current)
        return ocr!.windows.last!.model
    }

    @Test func 首选外接_点了发送才问_识字与翻译各自确认_在翻译那里取消则翻译零请求() async throws {
        let model = try await give()
        #expect(model.phase == .unsent && model.engine.info.title == "视觉模型" && sent.isEmpty && titles.isEmpty)
        model.act(.send)
        #expect(await eventually { model.phase == .ready })
        #expect(titles == ["发送图片给视觉模型？"] && sent == ["ocr.example.invalid"] && system.calls.isEmpty)
        #expect(model.rows.allSatisfy { $0.confidence == nil && $0.frame == nil && !$0.isDoubtful } && !model.engine.info.givesLines && model.strip == nil)
        model.plainText = "Login failed\n改过的"
        reviewer.choice = .cancel
        #expect(model.translation?.id == "translate.text")
        model.translate()
        #expect(await eventually { titles.count == 2 })
        #expect(titles.last == "发送给云翻译？" && Translator.received == [[TextLine("Login failed"), TextLine("改过的")]])
        #expect(await eventually { bench.ledger.entries(of: "translate.demo").isEmpty })
        #expect(sent == ["ocr.example.invalid"] && clipboard.texts.isEmpty)
        // 没有翻译也照样能复制。
        model.copy()
        #expect(await eventually { clipboard.texts == ["Login failed\n改过的"] } && model.strip == nil)
    }
    @Test func 翻译_有人接收才出现_交出勾选并改过的行_跟着图不跟窗口() async throws {
        try providers.setPreferred(nil, for: .ocr)
        system.result = .success(.of(["一", "二", "三"]))
        reviewer.choice = .cancel
        let model = try await give()
        #expect(await eventually { model.phase == .ready })
        try await bench.runtime.disable(["translate.demo"])
        #expect(model.translation == nil)
        model.translate()
        try bench.runtime.enable(["translate.demo"])
        #expect(model.translation?.title == "翻译" && Translator.received.isEmpty)
        model.toggle(1); model.toggle(2); model.setText("改过的", of: 2)
        let version = source.current
        model.translate()
        #expect(await eventually { Translator.received.map { $0.map(\.text) } == [["二", "改过的"]] } && Translator.versions == [version])
        #expect(Translator.received[0][1].frame == CGRect(x: 10, y: 50, width: 100, height: 14))
        // 改字、改勾选、关掉这扇窗都不作废译文；图一改就作废。
        model.setText("再改", of: 2); model.toggle(0); model.close()
        #expect(version.isCurrent)
        source.advance()
        #expect(Translator.versions[0]?.isOutdated == true)
    }
    @Test func 来源只是关了_照样能翻译_不带版本() async throws {
        try providers.setPreferred(nil, for: .ocr)
        reviewer.choice = .cancel
        let model = try await give()
        #expect(await eventually { model.phase == .ready })
        source.close()
        #expect(model.phase == .ready && model.picture != nil)
        model.translate()
        #expect(await eventually { Translator.received.map { $0.map(\.text) } == [["系统认的"]] } && Translator.versions == [nil] && model.strip == nil)
    }
    @Test func 识字这步取消_回到还没发送_翻译不会被叫到() async throws {
        let model = try await give()
        reviewer.choice = .cancel
        model.act(.send)
        #expect(await eventually { model.phase == .unsent && titles.count == 1 })
        model.translate(); model.copy()
        for _ in 0..<20 { await Task.yield() }
        #expect(sent.isEmpty && Translator.received.isEmpty && clipboard.texts.isEmpty)
    }
    @Test func 改范围后旧确认无效() async throws {
        let model = try await give(), open = Gate()
        reviewer.open = open
        model.act(.send)
        #expect(await eventually { open.arrivals == 1 })
        model.crop(to: CGRect(x: 20, y: 10, width: 90, height: 40))
        #expect(await eventually { reviewer.dismissed == 1 } && model.phase == .unsent)
        open.open()
        for _ in 0..<20 { await Task.yield() }
        #expect(sent.isEmpty && model.phase == .unsent)
        reviewer.open = nil
        model.act(.send)
        #expect(await eventually { model.phase == .ready } && titles.count == 2 && sent.count == 1)
        #expect(reviewer.asked.last?.rows.first { $0.title == "图片" }?.value.hasPrefix("90 × 40，") == true)
    }
    @Test func 来源遮挡后_旧预览与旧结果都作废() async throws {
        let model = try await give(), open = Gate()
        reviewer.open = open
        model.act(.send)
        #expect(await eventually { open.arrivals == 1 })
        source.advance()
        #expect(model.phase == .changed && model.picture == nil)
        #expect(await eventually { reviewer.dismissed == 1 } && sent.isEmpty)
        open.open(); reviewer.open = nil
        // 遮好再交来：同一扇窗，重新等发送，发的是新的那张。
        let masked = try ImageRef(copying: TestImage.make(width: 160, height: 90), scale: 1, owner: bench.ledger.host)
        #expect(try await give(masked) === model && model.phase == .unsent)
        model.act(.send)
        #expect(await eventually { model.phase == .ready } && sent.count == 1)
        #expect(reviewer.asked.last?.rows.first { $0.title == "图片" }?.value.hasPrefix("160 × 90，") == true)
    }
    @Test func 对方嫌图太大_给两个按钮_改用系统识别不再发() async throws {
        let model = try await give()
        transport.script = .init(status: 413, text: "")
        model.act(.send)
        #expect(await eventually { model.strip?.acts == [.narrow, .useSystem] } && model.strip?.text.hasSuffix("MB，超过服务上限") == true)
        model.act(.useSystem)
        #expect(await eventually { model.phase == .ready } && model.rows.map(\.text) == ["系统认的"] && sent.count == 1 && system.calls.count == 1)
    }
    @Test func 打开只用系统自带_在途的停下_只剩系统且照常可用() async throws {
        let model = try await give()
        transport.script = .init(staysOpen: true)
        model.act(.send)
        #expect(await eventually { sent.count == 1 } && model.strip == .init(lead: .busy, text: "视觉模型", acts: [.stop]))
        providers.setSystemOnly(true)
        #expect(await eventually { model.phase == .failed(.service("已设为只用系统自带")) } && model.engines.map(\.info.title) == ["系统"])
        model.choose(.system)
        #expect(await eventually { model.phase == .ready } && model.rows.map(\.text) == ["系统认的"] && sent.count == 1)
        #expect(try await give().engine.info.id == .system)
    }
    @Test func 停止后不要迟到的结果_停用后账上为零() async throws {
        let model = try await give()
        transport.script = .init(staysOpen: true)
        model.act(.send)
        #expect(await eventually { sent.count == 1 })
        model.act(.stop)
        #expect(model.phase == .unsent)
        transport.push(#"{"choices":[{"message":{"content":"迟到"}}]}"#); transport.end()
        for _ in 0..<20 { await Task.yield() }
        #expect(model.phase == .unsent && model.rows.isEmpty)
        model.act(.send)
        #expect(await eventually { sent.count == 2 })
        try await bench.runtime.disable([OcrID.component])
        #expect(bench.ledger.entries(of: OcrID.component).isEmpty && transport.closed == transport.requests.count && bench.failures.isEmpty)
    }
    @Test func 首选要重新测试时写明是哪个_测过就回到还没发送() async throws {
        let id = try #require(providers.preferred(for: .ocr))
        var draft = try #require(providers.draft(of: id))
        draft.values[.model] = "另一个"
        try await providers.save(draft)
        let model = try await give()
        #expect(model.phase == .failed(.unavailable("视觉模型")) && model.strip == .init(lead: .failure, text: "「视觉模型」用不了") && system.calls.isEmpty)
        #expect(model.engines.last?.info.problem == "要先测试")
        model.recognize()
        #expect(await eventually { model.phase == .failed(.unavailable("视觉模型")) } && titles.isEmpty)
        answer("TAP 2468")
        _ = await providers.test(try #require(providers.draft(of: id)))
        #expect(model.phase == .unsent && model.engine.info.problem == nil)
    }
    @Test func 去掉外接识字_只剩系统_照常可用() async throws {
        let bare = Bench([PluginManifest(id: "ocr", title: "OCR", components: [WholeOcr.manifest])], types: [WholeOcr.self])
        bare.addHostServices(); _ = bare.addWorkload()
        let given = try ImageRef(copying: TestImage.make(), scale: 1, owner: bare.ledger.host)
        try await bare.run(OcrID.recognize, from: .pinMenu, input: .image(given))
        let model = try #require(bare.instance(WholeOcr.self)?.real.windows.last?.model)
        #expect(await eventually { model.phase == .ready } && model.engines.map(\.info.id) == [.system] && !model.canOpenServices)
        #expect(bare.instance(WholeOcr.self) != nil && sent.isEmpty)
    }
}
