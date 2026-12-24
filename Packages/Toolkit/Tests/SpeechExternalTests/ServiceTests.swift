import Contracts
import ExternalRequests
import Foundation
import Providers
import SpeechCommon
@testable import SpeechDictation
@testable import SpeechExternal
import Testing
import ToolkitTestSupport

@MainActor @Suite("外接转写：服务与首选") struct ServiceTests {
    private let clip = AudioClip(samples: Array(repeating: 8000, count: 1600))

    @Test("可以添加 whisper.cpp 与模型接口；whisper.cpp 只要地址") func kinds() async throws {
        let desk = try await Desk()
        #expect(desk.providers.kinds.map(\.id) == ["model", "whisper.cpp"] && desk.providers.kinds.allSatisfy { $0.uses == [.transcribe] })
        #expect(desk.providers.kinds.last?.fields.map(\.id) == [.address])
    }
    @Test("添加时测试：发一段合成的提示音，确认后才发") func probe() async throws {
        let desk = try await Desk(), asked = desk.reviewer.asked
        #expect(asked.map(\.title) == ["测试 whisper.cpp？", "测试云端转写？"] && desk.transport.requests.count == 2)
        for summary in asked {
            guard case .audio(let audio) = summary.content else { Issue.record("应当是录音"); return }
            #expect(audio.seconds == 2 && summary.alternative == nil && audio.levels.allSatisfy { $0 > 0.5 })
        }
        desk.reviewer.choice = .cancel
        let id = try await desk.add(.whisper) { $0.values[.address] = "http://127.0.0.1:9000" }
        #expect(desk.transport.requests.count == 2 && desk.providers.entries.first { $0.id == id }?.capability == .untested)
    }
    @Test("模型接口能主动取列表：只取一次，不弹确认；名字不算能力，选中的要测过才能用") func models() async throws {
        let desk = try await Desk(), names = #"{"data":[{"id":"whisper-1"},{"id":"demo-asr","input_modalities":["audio"]}]}"#, asked = desk.reviewer.asked.count
        var draft = ProviderDraft(.model, for: .transcribe)
        draft.values = [.name: "新接口", .address: "https://new.example.invalid"]   // 还没选模型就能取
        draft.secret = Secret(Desk.key)
        desk.transport.script = .init(text: names)
        draft.models = try await desk.providers.refreshModels(for: draft)
        let request = try #require(desk.requests.first)
        #expect(desk.requests.count == 1 && request.httpMethod == "GET" && request.httpBody == nil && request.url?.absoluteString == "https://new.example.invalid/v1/models" && desk.reviewer.asked.count == asked)
        #expect(desk.providers.models(for: draft).map(\.id) == ["whisper-1", "demo-asr"] && desk.providers.models(for: draft).allSatisfy { $0.state == .untested })
        draft.values[.model] = "demo-asr"
        let id = try await desk.providers.save(draft), entry = try #require(desk.providers.entries.first { $0.id == id })
        #expect(entry.models.map(\.id) == ["whisper-1", "demo-asr"] && entry.service.model == "demo-asr" && desk.providers.choices(for: .transcribe).last?.state == .needsTest)
        desk.transport.script = Desk.said
        #expect(try await desk.providers.test(try #require(desk.providers.draft(of: id))).result.get() == .verified)
        try desk.providers.setPreferred(id, for: .transcribe)
        #expect(desk.requests.count == 2 && desk.requests[1].carries("demo-asr"))
        // whisper.cpp 用哪个模型由它自己定，没有列表可取。
        await #expect(throws: ExternalError.malformed) { try await desk.providers.refreshModels(for: try #require(desk.providers.draft(of: desk.whisper))) }
        #expect(desk.requests.count == 2)
    }
    @Test("「只用系统自带」时，两种转写服务的测试、取列表与转写都是零请求、零确认") func systemOnly() async throws {
        let desk = try await Desk(), transcription = try desk.transcription
        desk.providers.setSystemOnly(true)
        for id in [desk.whisper, desk.cloud] {
            let draft = try #require(desk.providers.draft(of: id))
            await #expect(throws: ExternalError.systemOnly) { try await desk.providers.test(draft).result.get() }
            await #expect(throws: id == desk.cloud ? ExternalError.systemOnly : .malformed) { try await desk.providers.refreshModels(for: draft) }
        }
        #expect(transcription.choice == .system)
        #expect(try await transcription.transcribe(clip, language: "zh-CN") {} == .noService)
        #expect(desk.requests.isEmpty && desk.asked.isEmpty)
    }
    @Test("菜单里没测过的、密钥无效的灰掉并写明原因，选了不生效") func menu() async throws {
        let desk = try await Desk()
        let fresh = try await desk.add(.whisper, isTested: false) { $0.values[.address] = "http://127.0.0.1:9000" }
        desk.transport.script = .init(status: 401, text: "")
        let refused = try await desk.add(.model) { $0.values = [.name: "旧接口", .address: "https://old.example.invalid", .model: "m"]; $0.secret = Secret("坏的") }
        let model = DictationSettingsModel(desk.bench.settingsContext(for: DictationComponent.manifest.id), engine: desk.engine)
        #expect(model.recognition == .service(desk.cloud.rawValue))
        #expect(model.recognitions.map(\.title) == ["系统", "whisper.cpp", "云端转写", "whisper.cpp 2", "旧接口"])
        #expect(model.recognitions.map(\.note) == ["不联网", "127.0.0.1:8080", "asr.example.invalid", "要先测试", "密钥无效"] && model.recognitions.map(\.isEnabled) == [true, true, true, false, false])
        for id in [fresh, refused] {
            model.recognition = .service(id.rawValue)
            #expect(desk.providers.preferred(for: .transcribe) == desk.cloud)
        }
        model.recognition = .service(desk.whisper.rawValue)
        #expect(desk.providers.preferred(for: .transcribe) == desk.whisper && model.recognition == .service(desk.whisper.rawValue))
        model.recognition = .system
        #expect(desk.providers.preferred(for: .transcribe) == nil && model.recognition == .system)
        #expect(desk.requests.count == 1)   // 只有「旧接口」的那次测试；看菜单、换首选都不联网
    }
    @Test("只列转写的服务，两处首选是同一份，变了有通知") func shared() async throws {
        let desk = try await Desk(), transcription = try desk.transcription
        desk.providers.add(.chatTranslation)
        var other = ProviderDraft(.model, for: .translate)
        other.values = [.name: "翻译用的", .address: "https://api.example.invalid", .model: "m"]
        try await desk.providers.save(other)
        #expect(transcription.services.map(\.title) == ["whisper.cpp", "云端转写"])
        var turns = 0
        let watch = transcription.changes.observe { turns += 1 }
        try desk.providers.setPreferred(desk.whisper, for: .transcribe)
        #expect(turns == 1 && transcription.choice == .service(desk.whisper.rawValue))
        transcription.choice = .system
        #expect(turns == 2 && desk.providers.preferred(for: .transcribe) == nil)
        watch.cancel()
    }
    @Test("首选的服务删掉后不换成别的：听写开始前就提示去添加") func removed() async throws {
        let desk = try await Desk(), transcription = try desk.transcription
        try await desk.providers.remove(desk.cloud)
        #expect(transcription.choice == .service(desk.cloud.rawValue) && transcription.services.map(\.title) == ["whisper.cpp"])
        #expect(try await transcription.transcribe(clip, language: "zh-CN") {} == .noService)
        _ = try await desk.bench.router.start(Invocation(action: DictationComponent.start, source: .menu)).value
        #expect(desk.tip == .noService && desk.captures.isEmpty && desk.requests.isEmpty)
    }
    @Test("发出前通知一次；没确认就不通知") func onSend() async throws {
        let desk = try await Desk(), transcription = try desk.transcription
        var turns = 0, sent = -1
        #expect(try await transcription.transcribe(clip, language: "zh-CN") { turns += 1; sent = desk.requests.count } == .text("周四下午三点交付"))
        #expect(turns == 1 && sent == 0 && desk.requests.count == 1)
        desk.reviewer.choice = .cancel
        await #expect(throws: ActionError.cancelled) { try await transcription.transcribe(clip, language: "zh-CN") { turns += 1 } }
        desk.reviewer.choice = .alternative
        #expect(try await transcription.transcribe(clip, language: "zh-CN") { turns += 1 } == .rerecord)
        #expect(turns == 1 && desk.requests.count == 1)
    }
    @Test("功能关掉以后，留在手里的这一份什么也做不了") func revoked() async throws {
        let desk = try await Desk(), (owner, end) = desk.bench.ledger.hostLease()
        let transcription = try desk.bench.capabilities.context(for: owner, manifest: DictationComponent.manifest).service(.clipTranscription)
        end()
        transcription.choice = .system
        #expect(desk.providers.preferred(for: .transcribe) == desk.cloud)
        await #expect(throws: ActionError.self) { try await transcription.transcribe(clip, language: "zh-CN") {} }
        #expect(desk.asked.isEmpty && desk.requests.isEmpty)
    }
}
