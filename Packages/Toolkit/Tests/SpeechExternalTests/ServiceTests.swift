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
    @Test("菜单里的名称与第二行照画板；没测过的、密钥无效的写明原因，选了不生效") func menu() async throws {
        let desk = try await Desk()
        let fresh = try await desk.add(.whisper, isTested: false) { $0.values[.address] = "http://127.0.0.1:9000" }
        desk.transport.script = .init(status: 401, text: "")
        let refused = try await desk.add(.model) { $0.values = [.name: "旧接口", .address: "https://old.example.invalid", .model: "m"]; $0.secret = Secret("坏的") }
        let model = DictationSettingsModel(desk.bench.settingsContext(for: DictationComponent.manifest.id), engine: desk.engine)
        #expect(model.recognition == "云端转写")
        #expect(model.recognitions.map(\.title) == ["系统", "whisper.cpp", "云端转写", "whisper.cpp 2", "旧接口", "-", "服务设置…"])
        #expect(model.recognitions.map(\.detail) == ["不联网", "127.0.0.1:8080", "asr.example.invalid", "127.0.0.1:9000，要先测试", "old.example.invalid，密钥无效", nil, nil])
        for id in [fresh, refused] {
            model.recognitions.first { $0.title == desk.providers.configuration(of: id)?.name }?.run()
            #expect(desk.providers.preferred(for: .transcribe) == desk.cloud)
        }
        model.recognitions[1].run()
        #expect(desk.providers.preferred(for: .transcribe) == desk.whisper && model.recognition == "whisper.cpp" && model.recognitions[1].isOn)
        model.recognitions[0].run()
        #expect(desk.providers.preferred(for: .transcribe) == nil && model.recognition == "系统")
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
