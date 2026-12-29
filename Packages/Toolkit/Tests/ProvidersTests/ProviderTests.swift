import Contracts
import CoreText
import ExternalRequests
import Foundation
@testable import Providers
import Synchronization
import Testing
import ToolkitTestSupport

/// 只登记不发送的适配器，用来看表单。
private struct Silent: ExternalAdapter {
    func draft(_ input: Void, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft { RequestDraft(content: .text("样本")) }
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication { .bearer(secret) }
    func reader() -> WholeResponse<String> { WholeResponse { String(decoding: $0, as: UTF8.self) } }
}
private func silent(_ kind: ProviderKind, _ purpose: ServicePurpose) -> ProviderSupport { ProviderSupport(kind, for: purpose, adapter: Silent()) {} }

@MainActor @Suite struct 服务类型与表单 {
    @Test func 只列已交付的类型与用途() {
        let desk = Desk(silent(.whisper, .transcribe), .chatTranslation, silent(.youdao, .translate), silent(.paddleOCR, .ocr), silent(.deepL, .translate), .chatVision)
        #expect(desk.providers.kinds.map(\.title) == ["DeepL", "有道", "模型接口", "PaddleOCR", "whisper.cpp"])
        #expect(desk.providers.kinds.map(\.uses) == [[.translate], [.translate], [.ocr, .translate], [.ocr], [.transcribe]])
        #expect(ProviderCenter(preferences: MemoryPreferences(), secrets: MemorySecrets()).kinds.isEmpty)
    }
    @Test func 各类型要填的格子() {
        func titles(_ kind: ProviderKind) -> [String] { kind.fields.map { $0.title + ($0.isRequired ? "" : "?") } }
        #expect(titles(.deepL) == ["套餐", "密钥"] && titles(.youdao) == ["应用 ID", "应用密钥"] && titles(.model) == ["名称", "地址", "密钥?", "模型"])
        #expect(titles(.paddleOCR) == ["地址", "密钥?"] && titles(.whisper) == ["地址"])
    }
    @Test func 免费额度的四家排在有道后面_说明与申请入口都在() throws {
        let kinds = [ProviderKind.google, .azure, .niutrans, .libreTranslate]
        let desk = Desk(.chatTranslation, silent(.libreTranslate, .translate), silent(.niutrans, .translate), silent(.azure, .translate), silent(.google, .translate), silent(.youdao, .translate), silent(.deepL, .translate))
        #expect(desk.providers.kinds.map(\.title) == ["DeepL", "有道", "谷歌翻译", "微软翻译", "小牛翻译", "LibreTranslate", "模型接口"])
        #expect(kinds.map(\.id) == ["google", "azure", "niutrans", "libretranslate"])
        #expect(kinds.map { $0.fields.map { $0.title + ($0.isRequired ? "" : "?") } } == [["密钥"], ["密钥", "区域?"], ["应用 ID", "密钥"], ["地址", "密钥?"]])
        #expect(kinds.map(\.address) == ["https://translation.googleapis.com", "https://api.cognitive.microsofttranslator.com", "https://api.niutrans.com", nil])
        #expect(kinds.allSatisfy { $0.note?.isEmpty == false && $0.note?.hasSuffix("。") == false && !$0.hasModels } && ProviderKind.google.note?.contains("超出会扣费") == true)
        for kind in kinds + [.deepL] { #expect(try #require(kind.signUp).scheme == "https") }
        #expect(kinds.map { $0.legal != nil } == [true, false, false, false] && ProviderKind.google.legal?.hasPrefix("THIS SERVICE MAY CONTAIN TRANSLATIONS POWERED BY GOOGLE.") == true)
        #expect(ProviderKind.youdao.note == nil && ProviderKind.model.signUp == nil)
    }
    @Test func 申请与查看密钥的网址照规格的表() {
        let links: [(ProviderKind, String?, String?)] = [
            (.deepL, "https://www.deepl.com/pro#api", "https://www.deepl.com/your-account/keys"),
            (.youdao, "https://ai.youdao.com/console/#/app-overview/create-application", "https://ai.youdao.com/console/"),
            (.google, "https://console.cloud.google.com/apis/enableflow?apiid=translate.googleapis.com", "https://console.cloud.google.com/apis/credentials"),
            (.azure, "https://portal.azure.com/#create/Microsoft.CognitiveServicesTextTranslation", nil),
            (.niutrans, "https://niutrans.com", "https://niutrans.com/cloud/api/list"),
            (.libreTranslate, "https://docs.libretranslate.com/guides/installation/", nil),
            (.model, nil, nil), (.paddleOCR, nil, nil), (.whisper, nil, nil),
        ]
        for (kind, signUp, keys) in links { #expect(kind.signUp?.absoluteString == signUp && kind.keys?.absoluteString == keys, "\(kind.title)") }
    }
    /// 网址不在「//」后面断开，哪种宽度都一样。
    @Test func 英文说明里的网址不拆开() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            let note = try #require(ProviderKind.libreTranslate.note), text = NSAttributedString(string: note, attributes: [.font: CTFontCreateUIFontForLanguage(.system, 12, nil)!])
            #expect(note.contains("localhost:5001"))
            let setter = CTTypesetterCreateWithAttributedString(text)
            for width in stride(from: 120.0, through: 600, by: 2) {
                var start = 0
                while start < text.length {
                    let count = max(CTTypesetterSuggestLineBreak(setter, start, width), 1), line = (note as NSString).substring(with: NSRange(location: start, length: count))
                    #expect(!line.trimmingCharacters(in: ["\u{2060}"]).hasSuffix("//"), "\(width) \(line)")
                    start += count
                }
            }
        }
    }
    @Test func 自建的可以没有密钥_本机才许用HTTP() async throws {
        let desk = Desk(silent(.libreTranslate, .translate))
        var draft = ProviderDraft(.libreTranslate, for: .translate)
        for (address, problem) in [("http://localhost:5001", nil), ("https://translate.example.invalid/lt", nil), ("http://192.168.1.2:5000", "不是本机地址，要用 https")] as [(String, String?)] {
            draft.values[.address] = address
            #expect(desk.providers.problems(in: draft)[.address] == problem)
        }
        draft.values[.address] = "http://localhost:5001"
        draft.test = await desk.providers.test(draft)
        let entry = try desk.entry(try await desk.providers.save(draft))
        #expect(entry.connection == .ok && entry.capability == .verified && entry.service.credential == nil)
    }
    @Test func 地址不安全_没填的格子都说得出_且不联网() async throws {
        let desk = Desk(.chatTranslation, silent(.paddleOCR, .ocr), silent(.youdao, .translate)), providers = desk.providers
        var paddle = ProviderDraft(.paddleOCR, for: .ocr)
        #expect(providers.problems(in: paddle) == [.address: "要填地址"])
        paddle.values[.address] = "http://ocr.example.invalid/ocr"
        #expect(providers.problems(in: paddle) == [.address: "不是本机地址，要用 https"])
        paddle.values[.address] = "ocr"
        #expect(providers.problems(in: paddle) == [.address: "地址无效"])
        paddle.values[.address] = " http://127.0.0.1:8080/ocr\n"
        #expect(providers.problems(in: paddle).isEmpty)
        #expect(providers.problems(in: ProviderDraft(.youdao, for: .translate)) == [.account: "要填应用 ID", .secret: "要填应用密钥"])
        #expect(providers.problems(in: desk.draft(model: " ")) == [.model: "要填模型"])
        await #expect(throws: ActionError.needsSetup("要填模型")) { try await providers.save(desk.draft(model: "")) }
        #expect(await failure { try await providers.refreshModels(for: desk.draft(address: "http://a.invalid")) } == .insecureAddress)
        #expect(desk.sent == 0 && providers.entries.isEmpty && desk.secrets.items.isEmpty)
    }
    @Test func 套餐决定主机_没有名称格的用类型名编号() async throws {
        let desk = Desk(silent(.deepL, .translate))
        var draft = ProviderDraft(.deepL, for: .translate)
        draft.secret = Secret("k")
        try await desk.providers.save(draft)
        draft.values[.address] = "https://api.deepl.com"
        try await desk.providers.save(draft)
        #expect(desk.providers.entries.map(\.service.name) == ["DeepL", "DeepL 2"] && desk.providers.entries.map(\.service.endpoint.host) == ["api-free.deepl.com", "api.deepl.com"])
    }
    /// 现有种类都没有把握，不填。
    @Test func 图片上限随种类与用途_组件与发送边界读到的一样_不落盘() async throws {
        #expect([ProviderKind.deepL, .youdao, .model, .paddleOCR, .whisper].allSatisfy { $0.imageLimit == nil })
        var limited = ProviderKind.model; limited.imageLimit = 10_000_000
        let supports = [silent(.model, .translate), silent(limited, .ocr)], desk = Desk(supports[0], supports[1])
        var draft = desk.draft(.ocr)
        let seeing = try await desk.providers.save(draft)
        draft.purpose = .translate
        let translating = try await desk.providers.save(draft)
        let directory: any ServiceDirectory = desk.providers
        #expect(directory.configuration(of: seeing)?.imageLimit == 10_000_000 && directory.configuration(of: translating)?.imageLimit == nil)
        #expect(try desk.entry(seeing).service == directory.configuration(of: seeing) && desk.providers.source.configuration(of: seeing) == directory.configuration(of: seeing))
        #expect(!desk.isSaved("imageLimit") && !desk.isSaved("10000000"))
        // 换一个版本登记了别的上限，存着的服务跟着换。
        var raised = limited; raised.imageLimit = 20_000_000
        let next = Desk(silent(raised, .ocr), preferences: MemoryPreferences(desk.preferences.data), secrets: desk.secrets)
        #expect(next.providers.configuration(of: seeing)?.imageLimit == 20_000_000 && next.providers.configuration(of: translating)?.imageLimit == nil)
    }
    /// 填了上限也照常确认、发送：核对两边用的是同一份。
    @Test func 有上限的服务照样测试与发送() async throws {
        var limited = ProviderKind.model; limited.imageLimit = 5
        let desk = Desk(ProviderSupport(limited, for: .translate, adapter: ChatCompletions(), sample: { .init(instruction: "译", content: .text("a"), streams: true) }))
        let id = try await desk.verified(), approval = try await desk.approve(desk.call(id)), sent = desk.sent
        _ = try await desk.client.send(desk.call(id), approval: approval)
        let saved = try #require(desk.providers.draft(of: id))
        #expect(desk.sent == sent + 1 && desk.providers.status(of: saved).connection == .ok)
    }
    @Test func 出错落在哪一格() {
        #expect(ProviderKind.youdao.id.hasAppSecret && ![ProviderKind.deepL, .google, .azure, .niutrans, .libreTranslate, .model].contains { $0.id.hasAppSecret })   // 与表单里那一格的名字一致
        #expect(ProviderKind.model.field(for: .unauthorized) == .secret && ProviderKind.model.field(for: .unreachable) == .address)
        #expect(ProviderKind.whisper.field(for: .unauthorized) == nil && ProviderKind.youdao.field(for: .unreachable) == nil && ProviderKind.model.field(for: .rateLimited) == nil)
    }
}

@MainActor @Suite struct 密钥 {
    @Test func 只存引用_偏好_清单与转储里都没有明文() async throws {
        let desk = Desk(), id = try await desk.verified(), entry = try desk.entry(id), draft = try #require(desk.providers.draft(of: id))
        #expect(Array(desk.secrets.items.values) == [Desk.key] && desk.secrets.items.keys.first == entry.service.credential?.id)
        #expect(entry.service.credential?.origin == "https://api.example.invalid")
        var typed = desk.draft()
        typed.test = await desk.providers.test(typed)
        var dumped = ""
        dump([entry as Any, draft, typed, desk.providers.kinds], to: &dumped)
        for text in [String(decoding: try #require(desk.preferences.data), as: UTF8.self), dumped, String(reflecting: typed)] { #expect(!text.contains("机密")) }
        #expect(draft.secret == nil && desk.providers.keepsSecret(draft))   // 编辑时不回显
    }
    @Test func 组件拿到的目录取不出密钥() async throws {
        let desk = Desk(), bench = Bench(), id = try await desk.verified()
        bench.capabilities.register(.providers) { [providers = desk.providers] _ in providers }
        let manifest = ComponentManifest(id: "demo", title: "试", enabledByDefault: true, actions: [], optional: [Capability.providers.id])
        let directory = try bench.capabilities.context(for: bench.ledger.host, manifest: manifest).service(.providers), credential = try #require(try desk.entry(id).service.credential)
        let reads = desk.secrets.reads
        #expect(await failure { try await directory.secret(for: credential) } == .unauthorized && desk.secrets.reads == reads)
        #expect(try await desk.providers.source.secret(for: credential).value == Desk.key)
    }
    @Test func 换密钥_旧的删掉_旧确认与旧验证失效() async throws {
        let desk = Desk(), id = try await desk.verified(), old = try #require(try desk.entry(id).service.credential)
        let approval = try await desk.approve(desk.call(id)), sent = desk.sent
        var draft = try #require(desk.providers.draft(of: id))
        draft.secret = Secret("sk-新的\n")
        #expect(desk.providers.status(of: draft) == (.needsRetest, .untested))   // 不等保存，填上就不算了
        try await desk.providers.save(draft)
        let new = try desk.entry(id)
        #expect(new.service.credential?.version == old.version + 1 && new.connection == .needsRetest && new.capability == .untested)
        #expect(await eventually { Array(desk.secrets.items.values) == ["sk-新的"] })
        #expect(!approval.isValid)
        #expect(await failure { try await desk.client.send(desk.call(id), approval: approval) } == .stale && desk.sent == sent)
    }
    @Test func 换地址不带走旧密钥() async throws {
        let desk = Desk(), id = try await desk.verified()
        var draft = try #require(desk.providers.draft(of: id))
        draft.values[.address] = "https://evil.invalid/v1"
        #expect(!desk.providers.keepsSecret(draft) && desk.providers.status(of: draft) == (.needsRetest, .untested))
        _ = await desk.providers.test(draft)
        #expect(desk.transport.requests.last?.url?.host() == "evil.invalid" && desk.transport.requests.last?.value(forHTTPHeaderField: "Authorization") == nil)
        try await desk.providers.save(draft)
        #expect(try desk.entry(id).service.credential == nil)
        #expect(await eventually { desk.secrets.items.isEmpty })
        // 密钥必填的类型，要重新填才存得下。
        let deepL = Desk(silent(.deepL, .translate))
        var form = ProviderDraft(.deepL, for: .translate)
        form.secret = Secret("k")
        var edit = try #require(deepL.providers.draft(of: try await deepL.providers.save(form)))
        #expect(deepL.providers.problems(in: edit).isEmpty)
        edit.values[.address] = "https://api.deepl.com"
        #expect(deepL.providers.problems(in: edit) == [.secret: "要填密钥"])
    }
    @Test func 存不进钥匙串或偏好_什么都不变() async throws {
        let desk = Desk(), id = try await desk.verified(), before = desk.providers.entries, data = desk.preferences.data, items = desk.secrets.items
        var draft = try #require(desk.providers.draft(of: id))
        draft.secret = Secret("新"); draft.values[.name] = "改名"
        desk.secrets.canWrite = false
        await #expect(throws: ActionError.failed(.internalError, "密钥没有存进钥匙串")) { try await desk.providers.save(draft) }
        desk.secrets.canWrite = true; desk.preferences.canSave = false
        await #expect(throws: ActionError.failed(.internalError, "设置没有保存成功")) { try await desk.providers.save(draft) }
        await #expect(throws: ActionError.failed(.internalError, "设置没有保存成功")) { try await desk.providers.remove(id) }
        #expect(desk.providers.entries == before && desk.preferences.data == data && desk.secrets.items == items)
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct 模型列表 {
    private let names = #"{"object":"list","data":[{"id":"demo-vision-7b"},{"id":"demo-vision-mini","architecture":{"input_modalities":["text","image"]}},{"id":"demo-text-3b","input_modalities":["text"]},{"id":"m-4","capabilities":{"vision":true}},{"id":"m-4"},{"id":""}]}"#
    @Test func 名字不算能力_只认厂商写明的() async throws {
        let desk = Desk()
        desk.transport.script = .init(text: names)
        var draft = desk.draft(.ocr)
        draft.models = try await desk.providers.refreshModels(for: draft)
        #expect(desk.providers.models(for: draft).map(\.id) == ["demo-vision-7b", "demo-vision-mini", "demo-text-3b", "m-4"])
        #expect(desk.providers.models(for: draft).map(\.state) == [.untested, .claimed, .incompatible(.noImages), .claimed])
        draft.purpose = .translate   // 换用途重新标，不必再取
        #expect(desk.providers.models(for: draft).allSatisfy { $0.state == .untested })
        let request = try #require(desk.transport.requests.first)
        #expect(desk.sent == 1 && request.httpMethod == "GET" && request.httpBody == nil && request.url?.absoluteString == "https://api.example.invalid/v1/models" && desk.reviewer.asked.isEmpty)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Desk.key)")
        #expect(desk.preferences.data == nil && desk.secrets.items.isEmpty)   // 没保存之前不留东西
    }
    @Test func 取到的随保存存下_重启仍在_启动与查看不发请求() async throws {
        let desk = Desk()
        desk.transport.script = .init(text: names)
        var draft = desk.draft(.ocr)
        draft.values[.model] = nil   // 还没选模型就能取
        draft.models = try await desk.providers.refreshModels(for: draft)
        draft.values[.model] = "demo-vision-mini"
        let id = try await desk.providers.save(draft), later = desk.relaunched(), entry = try later.entry(id)
        #expect(entry.models.count == 4 && entry.modelsUpdated == desk.clock && entry.capability == .claimed && entry.connection == .untested)
        #expect(later.providers.choices(for: .ocr).last?.state == .needsTest)   // 厂商称支持不等于能用
        _ = later.providers.draft(of: id).map(later.providers.models)
        #expect(later.sent == 0 && desk.sent == 1 && later.secrets.reads == 0)
    }
    @Test func 失败时旧列表与时间都留着() async throws {
        let desk = Desk()
        desk.transport.script = .init(text: names)
        let id = try await desk.providers.save(desk.draft(.ocr)), draft = try #require(desk.providers.draft(of: id))
        _ = try await desk.providers.refreshModels(for: draft)
        let before = try desk.entry(id)
        #expect(before.models.count == 4 && desk.providers.modelsUpdated(for: draft) == desk.clock)
        var moved = draft
        moved.values[.address] = "https://other.example.invalid/v1"
        #expect(desk.providers.modelsUpdated(for: moved) == nil && desk.providers.modelsUpdated(for: desk.draft(.ocr)) == nil)   // 换了地址或另起一份，都不沿用
        desk.clock += 3600
        for (script, error) in [(FakeTransport.Script(status: 401), ExternalError.unauthorized), (.init(status: 404), .rejected("这个服务没有模型列表")), (.init(text: "<html>"), .badResponse),
                                (.init(error: URLError(.timedOut), failsBeforeReply: true), .noReply(mayCharge: false)), (.init(error: URLError(.cannotConnectToHost), failsBeforeReply: true), .unreachable)] {
            desk.transport.script = script
            #expect(await failure { try await desk.providers.refreshModels(for: draft) } == error)
            #expect(try desk.entry(id) == before)
        }
        desk.transport.script = .init(text: #"{"data":[]}"#)
        #expect(try await desk.providers.refreshModels(for: draft).updated == desk.clock)
        #expect(try desk.entry(id).models.map(\.id) == ["demo-vision-7b"] && desk.entry(id).modelsUpdated == desk.clock)   // 空列表也是结果，正在用的那个留着
    }
    @Test func 旧版Ollama换它自己的接口_地址带路径的不试() async throws {
        let desk = Desk()
        desk.transport.script = .init(status: 404)
        #expect(await failure { try await desk.providers.refreshModels(for: desk.draft(address: "http://127.0.0.1:11434", key: nil)) } == .rejected("这个服务没有模型列表"))
        #expect(desk.transport.requests.map { $0.url?.absoluteString } == ["http://127.0.0.1:11434/v1/models", "http://127.0.0.1:11434/api/tags"])
        _ = await failure { try await desk.providers.refreshModels(for: desk.draft()) }
        #expect(desk.sent == 3)
        desk.transport.script = .init(text: #"{"models":[{"name":"qwen:7b","model":"qwen:7b"},{"name":"llava","capabilities":["completion","vision"]}]}"#)
        var draft = desk.draft(.ocr, address: "http://127.0.0.1:11434", key: nil, model: "")
        draft.models = try await desk.providers.refreshModels(for: draft)
        #expect(desk.providers.models(for: draft).map(\.id) == ["qwen:7b", "llava"] && desk.providers.models(for: draft).map(\.state) == [.untested, .claimed])
    }
    @Test func 换了地址的列表不沿用() async throws {
        let desk = Desk()
        desk.transport.script = .init(text: names)
        var draft = desk.draft(.ocr)
        draft.models = try await desk.providers.refreshModels(for: draft)
        draft.values[.address] = "https://other.invalid/v1"
        #expect(desk.providers.models(for: draft).map(\.id) == ["demo-vision-7b"])   // 只剩自己填的
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct 测试与验证 {
    @Test func 先确认_发一次合成样本_通过后随保存存下() async throws {
        let desk = Desk()
        var draft = desk.draft()
        draft.test = await desk.providers.test(draft)
        let summary = try #require(desk.reviewer.asked.first), request = try #require(desk.transport.requests.first)
        #expect(summary.title == "测试模型？" && summary.confirm == "测试" && summary.content == .text("Hello, world.") && desk.sent == 1)
        #expect(summary.rows.map(\.title) == ["地址", "模型", "指令", "费用"] && summary.rows.allSatisfy { ["地址", "费用"].contains($0.title) || request.carries($0.value) })
        #expect(request.carries("Hello, world.") && request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Desk.key)")
        #expect(draft.test?.state == .verified && desk.providers.status(of: draft) == (.ok, .verified) && desk.providers.entries.isEmpty && desk.secrets.items.isEmpty)
        let id = try await desk.providers.save(draft), entry = try desk.relaunched().entry(id)
        #expect(entry.connection == .ok && entry.capability == .verified && entry.streams && desk.sent == 1)
    }
    @Test func 不分段返回的记成不分段() async throws {
        let desk = Desk()
        desk.transport.script = Desk.answer("你好")
        var draft = desk.draft()
        draft.test = await desk.providers.test(draft)
        let entry = try desk.entry(try await desk.providers.save(draft))
        #expect(entry.capability == .verified && !entry.streams)
    }
    @Test func 看不见图的模型不算数() async throws {
        let desk = Desk(), draft = desk.draft(.ocr)
        for (script, state) in [(Desk.answer("TAP 2468"), CapabilityState.verified), (Desk.answer("图里有一只猫"), .incompatible(.sampleUnread)),
                                (.init(status: 400, text: #"{"error":"this model does not support image input"}"#), .incompatible(.noImages))] {
            desk.transport.script = script
            #expect(await desk.providers.test(draft).state == state)
        }
        guard case .image(let png)? = desk.reviewer.asked.first?.content else { Issue.record("应当先看到样图"); return }
        #expect(png == ProviderSample.png && desk.transport.requests.first?.carries(png.base64EncodedString()) == true)
    }
    enum Change: CaseIterable { case address, key, model, purpose, name }
    @Test(arguments: Change.allCases) func 测完又改_旧结果不算_只改名照旧(change: Change) async throws {
        let desk = Desk()
        var draft = desk.draft()
        draft.test = await desk.providers.test(draft)
        switch change {
        case .address: draft.values[.address] = "https://other.invalid/v1"
        case .key: draft.secret = Secret("别的")
        case .model: draft.values[.model] = "m-2"
        case .purpose: draft.purpose = .ocr
        case .name: draft.values[.name] = "新名字"
        }
        #expect(desk.providers.status(of: draft).capability == (change == .name ? .verified : .untested))
        #expect(try desk.entry(try await desk.providers.save(draft)).capability == (change == .name ? .verified : .untested))
    }
    @Test(arguments: Change.allCases) func 改已存的配置_旧验证不沿用(change: Change) async throws {
        let desk = Desk(), id = try await desk.verified()
        var draft = try #require(desk.providers.draft(of: id))
        switch change {
        case .address: draft.values[.address] = "https://api.example.invalid/v2"
        case .key: draft.secret = Secret("别的")
        case .model: draft.values[.model] = "m-2"
        case .purpose: draft.purpose = .ocr
        case .name: draft.values[.name] = "新名字"
        }
        try await desk.providers.save(draft)
        let entry = try desk.entry(id)
        switch change {
        case .address, .key: #expect(entry.connection == .needsRetest && entry.capability == .untested)
        case .model, .purpose: #expect(entry.connection == .ok && entry.capability == .untested)
        case .name: #expect(entry.connection == .ok && entry.capability == .verified && entry.service.name == "新名字")
        }
        if change == .model {
            #expect(desk.providers.choices(for: .translate).last?.state == .needsTest)   // 连得上不等于这个模型能用
            // 换回测过的那个模型，不必再测。
            draft.values[.model] = "demo-vision-7b"
            try await desk.providers.save(draft)
            #expect(try desk.entry(id).capability == .verified)
        }
    }
    @Test func 失败怎么记() async throws {
        let desk = Desk(), id = try await desk.verified(), draft = try #require(desk.providers.draft(of: id))
        for script in [FakeTransport.Script(error: URLError(.notConnectedToInternet), failsBeforeReply: true), .init(error: URLError(.timedOut), failsBeforeReply: true), .init(status: 429), .init(status: 402), .init(status: 503)] {
            desk.transport.script = script
            #expect(await desk.providers.test(draft).error != nil)
            #expect(try desk.entry(id).capability == .verified && desk.entry(id).connection == .ok)   // 一时不行，不推翻原来的
        }
        desk.reviewer.choice = .cancel
        #expect(await desk.providers.test(draft).error == .cancelled)
        desk.reviewer.choice = .confirm
        desk.transport.script = .init(status: 400)
        #expect(await desk.providers.test(draft).error == .server(400))
        #expect(try desk.entry(id).capability == .untested)
        desk.transport.script = .init(status: 401)
        #expect(await desk.providers.test(draft).error == .unauthorized)
        #expect(try desk.entry(id).connection == .invalidKey && desk.relaunched().entry(id).connection == .invalidKey)
        // 新添加的也一样，没通过照样能存。
        var new = desk.draft()
        new.test = await desk.providers.test(new)
        #expect(try desk.entry(try await desk.providers.save(new)).connection == .invalidKey)
    }
    @Test(arguments: [ServicePurpose.translate, .ocr]) func 模型名里带vision_没有这个模型不记成不收图片(purpose: ServicePurpose) async throws {
        let desk = Desk()
        desk.transport.script = .init(status: 404, text: #"{"error":{"message":"model \"demo-vision-7b\" not found, try pulling it first"}}"#)
        var draft = desk.draft(purpose)
        draft.test = await desk.providers.test(draft)
        #expect(draft.test?.error == .server(404))
        let entry = try desk.entry(try await desk.providers.save(draft))
        #expect(entry.connection == .untested && entry.capability == .untested && desk.providers.choices(for: purpose).last?.state == .needsTest)
    }
    @Test func 没发出去的不推翻原来的验证() async throws {
        let desk = Desk(), id = try await desk.verified(), draft = try #require(desk.providers.draft(of: id)), sent = desk.sent
        desk.secrets.canRead = false
        #expect(await desk.providers.test(draft).error == .noSecret && desk.sent == sent)
        #expect(try desk.entry(id).capability == .verified && desk.entry(id).connection == .ok && desk.providers.choices(for: .translate).last?.state == .ready)
        for error in [ExternalError.malformed, .unsuitable(.other("太长")), .badAddress, .insecureAddress] {
            var health = Health()
            health.connection = .ok; health.verdicts["m"] = ProviderVerdict()
            health.apply(ProviderTest(result: .failure(error), streams: false, connection: nil, purpose: .translate, model: "m"))
            #expect(health.connection == .ok && health.verdicts["m"] == ProviderVerdict(), "\(error)")
        }
    }
    @Test(arguments: [(500, true), (503, true), (599, true), (400, false), (600, false), (400074, false)]) func 只有5xx算对方一时不行(_ code: Int, _ stays: Bool) {
        var health = Health()
        health.connection = .ok; health.verdicts["m"] = ProviderVerdict()
        health.apply(ProviderTest(result: .failure(.server(code)), streams: false, connection: nil, purpose: .translate, model: "m"))
        #expect(health.connection == .ok && (health.verdicts["m"] == ProviderVerdict()) == stays)
    }
    @Test func 等结果时改了配置_迟到的不写回() async throws {
        let desk = Desk(), id = try await desk.verified(), draft = try #require(desk.providers.draft(of: id)), count = desk.sent
        desk.transport.script = .init(staysOpen: true)
        let testing = Task { await desk.providers.test(draft) }
        #expect(await eventually { desk.sent == count + 1 } && desk.providers.inFlight == 1)
        var changed = draft
        changed.values[.address] = "https://api.example.invalid/v2"
        try await desk.providers.save(changed)
        desk.transport.push("data: {\"choices\":[{\"delta\":{\"content\":\"好\"}}]}\n\ndata: [DONE]\n\n"); desk.transport.end()
        #expect(await testing.value.state == .verified)
        #expect(try desk.entry(id).connection == .needsRetest && desk.entry(id).capability == .untested)
    }
    @Test func 停止测试_不留临时配置() async throws {
        let desk = Desk()
        desk.transport.script = .init(staysOpen: true)
        let testing = Task { await desk.providers.test(desk.draft()) }
        #expect(await eventually { desk.sent == 1 })
        testing.cancel()
        #expect(await testing.value.error == .cancelled && desk.providers.inFlight == 0 && desk.ledger.entries().isEmpty)
    }
}

@MainActor @Suite struct 首选 {
    @Test func 只收测过的_重启仍在() async throws {
        let desk = Desk(), good = try await desk.verified(), new = try await desk.providers.save(desk.draft()), providers = desk.providers
        #expect(providers.preferred(for: .translate) == nil && providers.choices(for: .translate).map(\.title) == ["系统翻译", "模型", "模型"] && providers.choices(for: .ocr).map(\.title) == ["系统"])
        #expect(providers.choices(for: .translate).map(\.state) == [.ready, .ready, .needsTest])
        #expect(throws: ActionError.needsSetup("要先测试")) { try providers.setPreferred(new, for: .translate) }
        #expect(throws: ActionError.needsSetup("服务已删除")) { try providers.setPreferred(good, for: .ocr) }   // 一份只管一种用途
        try providers.setPreferred(good, for: .translate)
        #expect(desk.relaunched().providers.preferred(for: .translate) == good)
        desk.transport.script = .init(status: 401)
        _ = await providers.test(try #require(providers.draft(of: good)))
        #expect(providers.choices(for: .translate)[1].state == .blocked("密钥无效") && providers.preferred(for: .translate) == good)   // 用不了也不替用户换
        try providers.setPreferred(nil, for: .translate)
        #expect(providers.preferred(for: .translate) == nil)
    }
    @Test func 删掉或换了用途的首选不悄悄换成别的() async throws {
        let desk = Desk(), id = try await desk.verified()
        try desk.providers.setPreferred(id, for: .translate)
        var draft = try #require(desk.providers.draft(of: id))
        draft.purpose = .ocr
        try await desk.providers.save(draft)
        #expect(desk.providers.choices(for: .translate).last == ProviderChoice(id: id, title: "模型", symbol: "cube", state: .blocked("换了用途")))
        try await desk.providers.remove(id)
        #expect(desk.providers.preferred(for: .translate) == id && desk.providers.choices(for: .translate).last == ProviderChoice(id: id, title: "已删除的服务", symbol: "server.rack", state: .blocked("已删除")))
    }
    @Test func 临时换模型不改配置也不改首选() async throws {
        let desk = Desk(), id = try await desk.verified()
        try desk.providers.setPreferred(id, for: .translate)
        let before = desk.providers.entries, data = desk.preferences.data, call = desk.call(id, model: "m-9")
        #expect(try await desk.client.send(call, approval: try await desk.approve(call)).text == "你好")
        #expect(desk.transport.requests.last?.carries("m-9") == true && desk.providers.entries == before && desk.preferences.data == data && desk.providers.preferred(for: .translate) == id)
    }
    @Test func 适配器没交付的服务仍可查看删除_不能选() async throws {
        let desk = Desk(), id = try await desk.verified(), without = Desk(silent(.deepL, .translate), preferences: MemoryPreferences(desk.preferences.data), secrets: desk.secrets)
        #expect(without.providers.entries.map(\.id) == [id] && without.providers.choices(for: .translate).last?.state == .blocked("这个版本不支持"))
        try await without.providers.remove(id)
        #expect(without.providers.entries.isEmpty && desk.secrets.items.isEmpty)
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct 不再询问 {
    /// 存好、测过，并在确认框里勾了「不再询问」。
    private func remembered(_ desk: Desk) async throws -> ServiceID {
        let id = try await desk.verified()
        desk.reviewer.choice = .confirmAndRemember
        _ = try await desk.approve(desk.call(id))
        desk.reviewer.choice = .cancel
        return id
    }
    private func asks(_ desk: Desk, _ id: ServiceID) async -> Bool { await failure { try await desk.approve(desk.call(id)) } == .cancelled }

    @Test func 勾了就存下_重启仍在_删掉服务一起没了() async throws {
        let desk = Desk(), id = try await remembered(desk), again = desk.relaunched()
        #expect(try desk.entry(id).skipsReview && again.entry(id).skipsReview && again.providers.skipsReview(of: id))
        again.reviewer.choice = .cancel
        #expect(await !asks(again, id) && again.reviewer.asked.isEmpty)
        let kept = try #require(again.providers.reviewConsent(of: id))
        try await again.providers.remove(id)
        #expect(again.providers.reviewConsent(of: id) == nil && !again.isSaved("consent"))
        again.providers.source.setReviewConsent(kept, of: id)   // 迟到的也写不回来
        #expect(!again.isSaved("consent"))
    }
    @Test func 收回后重新询问_存不下也当场算数() async throws {
        for canSave in [true, false] {
            let desk = Desk(), id = try await remembered(desk)
            desk.preferences.canSave = canSave
            desk.providers.setReviewConsent(nil, of: id)
            #expect(try !desk.entry(id).skipsReview)
            #expect(await asks(desk, id))
        }
    }
    @Test func 组件与设置拿到的目录只能收回_不能记住() async throws {
        let desk = Desk(), id = try await remembered(desk), kept = try #require(desk.providers.reviewConsent(of: id))
        desk.providers.setReviewConsent(nil, of: id)
        desk.providers.setReviewConsent(kept, of: id)
        #expect(try !desk.entry(id).skipsReview)
        #expect(await asks(desk, id))
    }
    enum Change: CaseIterable { case address, key, model, purpose, name }
    @Test(arguments: Change.allCases) func 改了配置就清掉_改回来也不复活_只改名留着(change: Change) async throws {
        let desk = Desk(), id = try await remembered(desk), before = try #require(desk.providers.draft(of: id))
        var draft = before
        switch change {
        case .address: draft.values[.address] = "https://api.example.invalid/v2"
        case .key: draft.secret = Secret("别的")
        case .model: draft.values[.model] = "m-2"
        case .purpose: draft.purpose = .ocr
        case .name: draft.values[.name] = "新名字"
        }
        try await desk.providers.save(draft)
        #expect(try desk.entry(id).skipsReview == (change == .name))
        try await desk.providers.save(before)
        #expect(try desk.entry(id).skipsReview == (change == .name))
        #expect(await asks(desk, id) == (change != .name))
    }
    /// 重启后图片上限与默认名才重新填上，不能因此当成改过。
    @Test func 重启后原样再存一次_照旧不问() async throws {
        let desk = Desk(), id = try await remembered(desk), again = desk.relaunched()
        try await again.providers.save(try #require(again.providers.draft(of: id)))
        #expect(try again.entry(id).skipsReview && again.providers.skipsReview(of: id))
    }
    @Test func 记着的那一项读不出来_只是重新询问() async throws {
        let desk = Desk(), id = try await remembered(desk), text = String(decoding: try #require(desk.preferences.data), as: UTF8.self)
        let broken = text.replacing(/"consent":\{[^}]*\}/, with: "\"consent\":1")
        #expect(broken != text)
        let again = Desk(preferences: MemoryPreferences(Data(broken.utf8)), secrets: desk.secrets)
        #expect(!again.providers.isSystemOnly)
        #expect(try !again.entry(id).skipsReview && again.entry(id).capability == .verified)
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct 只用系统自带与删除 {
    @Test(arguments: [ServicePurpose.ocr, .translate, .transcribe], ["https://api.example.invalid/v1", "http://127.0.0.1:11434"])
    func 打开后业务_列表_测试都是零请求(purpose: ServicePurpose, address: String) async throws {
        let desk = Desk(.chatVision, .chatTranslation, silent(.model, .transcribe))
        let id = try await desk.providers.save(desk.draft(purpose, address: address)), draft = try #require(desk.providers.draft(of: id))
        desk.providers.setSystemOnly(true)
        #expect(await failure { try await desk.approve(desk.call(id)) } == .systemOnly)
        #expect(await failure { try await desk.providers.refreshModels(for: draft) } == .systemOnly)
        #expect(await desk.providers.test(draft).error == .systemOnly)
        #expect(await desk.providers.test(desk.draft(purpose, address: address)).error == .systemOnly)
        #expect(await failure { try await desk.providers.refreshModels(for: desk.draft(purpose, address: address)) } == .systemOnly)
        #expect(desk.sent == 0 && desk.reviewer.asked.isEmpty && desk.secrets.reads == 0)
        #expect(desk.relaunched().providers.isSystemOnly)
    }
    @Test func 首选显示系统_关掉后自己回来_仍可查看改名删除() async throws {
        let desk = Desk(), id = try await desk.verified(), providers = desk.providers, sent = desk.sent
        try providers.setPreferred(id, for: .translate)
        providers.setSystemOnly(true)
        #expect(providers.preferred(for: .translate) == nil && providers.choices(for: .translate).last?.state == .blocked("已设为只用系统自带"))
        #expect(throws: ActionError.needsSetup("已设为只用系统自带")) { try providers.setPreferred(id, for: .translate) }
        try providers.setPreferred(nil, for: .translate)   // 本来就是系统，不冲掉存着的
        var draft = try #require(providers.draft(of: id))
        draft.values[.name] = "新名字"
        try await providers.save(draft)
        #expect(try desk.entry(id).service.name == "新名字" && desk.entry(id).capability == .verified)
        providers.setSystemOnly(false)
        #expect(providers.preferred(for: .translate) == id && desk.sent == sent)
        providers.setSystemOnly(true)
        try await providers.remove(id)
        #expect(providers.entries.isEmpty && desk.secrets.items.isEmpty)
    }

    /// 四个步骤各切一次：打开又马上关掉，旧的也不复活。
    enum Step: CaseIterable { case reviewing, testing, listing, streaming }
    @Test(arguments: Step.allCases) func 途中打开_当场作废_关掉不重放(step: Step) async throws {
        let desk = Desk(), id = try await desk.verified(), draft = try #require(desk.providers.draft(of: id)), before = try desk.entry(id), sent = desk.sent, gate = Gate()
        desk.transport.script = .init(staysOpen: true)
        var partials: [String] = []
        let approval = try await desk.approve(desk.call(id))
        if step == .reviewing { desk.reviewer.open = gate }
        let running = Task { () -> ExternalError? in
            switch step {
            case .reviewing, .testing: await desk.providers.test(draft).error
            case .listing: await failure { try await desk.providers.refreshModels(for: draft) }
            case .streaming: await failure { try await desk.client.send(desk.call(id), approval: approval) { partials.append($0.text) } }
            }
        }
        let expected = sent + (step == .reviewing ? 0 : 1)
        #expect(await eventually { step == .reviewing ? gate.arrivals == 1 : desk.sent == expected })
        if step == .streaming {
            desk.transport.push("data: {\"choices\":[{\"delta\":{\"content\":\"拒绝\"}}]}\n\n")
            #expect(await eventually { partials == ["拒绝"] })
        }
        #expect(desk.providers.inFlight == (step == .reviewing ? 0 : 1))
        desk.providers.setSystemOnly(true)
        desk.providers.setSystemOnly(false)
        // 切换那一刻就已了结，随后到的都算迟到；没拦住的话会真的收完，而不是卡着。
        desk.transport.script = Desk.translated
        gate.open()
        desk.transport.push(step == .listing ? #"{"data":[{"id":"迟到"}]}"# : "data: {\"choices\":[{\"delta\":{\"content\":\"访问\"}}]}\n\ndata: [DONE]\n\n"); desk.transport.end()
        #expect(await running.value == .systemOnly && desk.providers.inFlight == 0)
        for _ in 0..<50 { await Task.yield() }
        #expect(try desk.sent == expected && desk.entry(id) == before && partials == (step == .streaming ? ["拒绝"] : []))
        #expect(!approval.isValid && desk.ledger.entries().isEmpty && !desk.isSaved("迟到"))
    }

    @Test func 删除时在途的停下_密钥_结果与列表一起清掉() async throws {
        let desk = Desk(), id = try await desk.verified(), draft = try #require(desk.providers.draft(of: id)), sent = desk.sent
        desk.transport.script = .init(text: #"{"data":[{"id":"缓存里的模型"}]}"#)
        _ = try await desk.providers.refreshModels(for: draft)
        #expect(desk.isSaved("缓存里的模型"))
        desk.transport.script = .init(staysOpen: true)
        let approval = try await desk.approve(desk.call(id)), spare = try await desk.approve(desk.call(id))
        let sending = Task { await failure { try await desk.client.send(desk.call(id), approval: approval) } }, testing = Task { await desk.providers.test(draft).error }
        #expect(await eventually { desk.sent == sent + 3 })
        try await desk.providers.remove(id)
        desk.transport.end()
        #expect(await sending.value == .noService)
        #expect(await testing.value == .noService && !spare.isValid)
        #expect(desk.secrets.items.isEmpty && !desk.isSaved("缓存里的模型") && !desk.isSaved("example") && desk.providers.entries.isEmpty)
        await #expect(throws: ActionError.needsSetup("服务已删除")) { try await desk.providers.save(draft) }   // 开着的表单存不回来
    }
    @Test func 密钥没删掉会说_下次再删() async throws {
        let desk = Desk(), id = try await desk.verified(), credential = try #require(try desk.entry(id).service.credential)
        desk.secrets.canDelete = false
        await #expect(throws: ActionError.failed(.internalError, "服务已删除，密钥还在钥匙串里，下次再删")) { try await desk.providers.remove(id) }
        #expect(desk.providers.entries.isEmpty && desk.secrets.items.count == 1)
        #expect(await failure { try await desk.providers.source.secret(for: credential) } == .unauthorized)   // 留着也不再取用
        let later = desk.relaunched()
        later.secrets.canDelete = true
        try await later.providers.save(later.draft(key: nil))
        #expect(await eventually { later.secrets.items.isEmpty })
    }
    @Test func 重置读不出来的偏好_清掉没人认得的密钥_在用的留着() async throws {
        let old = Desk()
        _ = try await old.verified()
        let desk = Desk(preferences: MemoryPreferences(Data("坏的".utf8)), secrets: old.secrets), id = try await desk.providers.save(desk.draft(key: "新的")), new = try #require(try desk.entry(id).service.credential?.id)
        #expect(desk.secrets.items.count == 2)   // 没重置之前，原来那份也许还救得回来，不动
        desk.secrets.canRead = false
        desk.providers.finishReset()
        for _ in 0..<50 { await Task.yield() }
        #expect(desk.secrets.items.count == 2)
        // 这次列不出来，重启后下次保存再清。
        let later = desk.relaunched()
        later.secrets.canRead = true
        try await later.providers.save(later.draft(key: nil))
        #expect(await eventually { later.secrets.items == [new: "新的"] })
        #expect(try later.entry(id).service.credential?.id == new)
    }
    @Test func 重置时正在存的密钥不误删() async throws {
        let store = SlowSecrets(), providers = ProviderCenter(preferences: MemoryPreferences(), secrets: store)
        providers.add(.chatTranslation)
        var draft = ProviderDraft(.model, for: .translate)
        draft.values = [.name: "模型", .address: "https://api.example.invalid/v1", .model: "m"]; draft.secret = Secret("新的")
        let saving = Task { [draft] in try await providers.save(draft) }
        #expect(await eventually { store.gate.arrivals == 1 })   // 已写进钥匙串，配置还没存
        providers.finishReset()
        #expect(await eventually { store.listed.withLock { $0 } == 1 })
        for _ in 0..<50 { await Task.yield() }
        store.gate.open()
        _ = try await saving.value
        #expect(Array(store.inner.items.values) == ["新的"])
    }
    @Test func 偏好读不出来_按只用系统自带算() {
        let desk = Desk(preferences: MemoryPreferences(Data("坏的".utf8)))
        #expect(desk.providers.isSystemOnly && desk.providers.entries.isEmpty)
        #expect(!Desk().providers.isSystemOnly)
    }
}

/// 写完之后停住，由测试放行。
@MainActor private final class SlowSecrets: SecretStore {
    let inner = MemorySecrets(), gate = Gate(), listed = Mutex(0)
    func read(_ id: String) async throws(ExternalError) -> Secret { try await inner.read(id) }
    func write(_ secret: Secret, _ id: String) async -> Bool { let done = await inner.write(secret, id); await gate.wait(); return done }
    func delete(_ id: String) async -> Bool { await inner.delete(id) }
    func ids() async -> [String]? { listed.withLock { $0 += 1 }; return await inner.ids() }
}

/// 组件只凭 `.providers` 与 `.external` 两把钥匙走完一次，也是业务组件的样板。
@MainActor private final class Caller: Component {
    nonisolated static let manifest = ComponentManifest(id: "demo.model", title: "模型翻译", enabledByDefault: true, actions: [
        ActionDescriptor(id: "demo.go", title: "翻译", accepts: [.text], requires: [Capability.external.id, Capability.providers.id], effects: [.sendsNetwork]),
    ])
    private let external: ExternalClient, providers: any ProviderDirectory
    init(context: ComponentContext) throws(ActionError) { external = try context.service(.external); providers = try context.service(.providers) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        guard case .text(let text) = call.input else { throw .notAccepted }
        guard let id = providers.preferred(for: .translate), let entry = providers.entries.first(where: { $0.id == id }) else { throw .needsSetup("首选的翻译服务用不了") }
        let request = ExternalCall(ChatCompletions(), input: .init(instruction: "译成简体中文", content: .text(text), streams: entry.streams), service: id, following: call.version)
        do throws(ExternalError) {
            guard case .approved(let approval) = try await external.confirm(request) else { return .empty }
            return .text(try await external.send(request, approval: approval).text)
        } catch { throw error.actionError(service: entry.service.name, purpose: .translate) }
    }
    func shutdown() async throws(ActionError) {}
}
@MainActor @Suite struct 组件里使用服务 {
    @Test func 从添加_测试_设为首选到发出() async throws {
        let bench = Bench(Caller.self), transport = FakeTransport(), reviewer = FakeReviewer()
        let providers = bench.addProviders(.chatTranslation, transport: transport, reviewer: reviewer)
        await #expect(throws: ActionError.needsSetup("首选的翻译服务用不了")) { try await bench.run("demo.go", input: .text("denied")) }
        transport.script = Desk.translated
        var draft = ProviderDraft(try #require(providers.kinds.first), for: .translate)
        draft.values = [.name: "本机模型", .address: "http://127.0.0.1:11434", .model: "demo"]
        draft.test = await providers.test(draft)
        try providers.setPreferred(try await providers.save(draft), for: .translate)
        guard case .text("你好") = try await bench.run("demo.go", input: .text("denied")) else { Issue.record("没有译文"); return }
        #expect(transport.requests.count == 2 && transport.requests[1].carries("denied") && reviewer.asked.last?.title == "发送给本机模型？")
        providers.setSystemOnly(true)
        await #expect(throws: ActionError.needsSetup("首选的翻译服务用不了")) { try await bench.run("demo.go", input: .text("denied")) }
        #expect(transport.requests.count == 2)
    }
}
