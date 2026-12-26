import ExternalRequests
import Foundation
import Providers
import SpeechCommon
@testable import SpeechExternal
import Testing
import ToolkitTestSupport

@Suite("外接转写：请求与返回") struct AdapterTests {
    private let clip = AudioClip(samples: (0..<16_000).map { Int16($0 % 2 == 0 ? 4000 : -4000) })
    private func service(_ kind: ServiceKind, _ address: String, model: String? = nil) throws -> ServiceConfiguration {
        ServiceConfiguration(id: "s", name: "服务", kind: kind, purpose: .transcribe, endpoint: try ServiceEndpoint(address), model: model)
    }
    /// 按分界线拆开，核对每一段的头与内容。
    private func parts(_ draft: RequestDraft) throws -> [(head: String, value: Data)] {
        guard case .data(let body, let type) = draft.body else { throw ExternalError.malformed }
        let boundary = try #require(type.wholeMatch(of: /multipart\/form-data; boundary=([0-9a-f]{32})/)).1
        #expect(body.prefix(boundary.count + 4) == Data("--\(boundary)\r\n".utf8) && body.suffix(boundary.count + 8) == Data("\r\n--\(boundary)--\r\n".utf8))
        var rest = body.dropFirst(boundary.count + 4), found: [(String, Data)] = []
        while let end = rest.range(of: Data("\r\n--\(boundary)".utf8)) {
            let part = rest[rest.startIndex..<end.lowerBound], gap = try #require(part.range(of: Data("\r\n\r\n".utf8)))
            found.append((String(decoding: part[part.startIndex..<gap.lowerBound], as: UTF8.self), Data(part[gap.upperBound...])))
            rest = rest[min(end.upperBound + 2, rest.endIndex)...]
        }
        return found
    }
    private func field(_ name: String) -> String { "Content-Disposition: form-data; name=\"\(name)\"" }
    private let file = "Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav"

    @Test("whisper.cpp：只有录音、语言与返回格式，没有鉴权") func whisper() throws {
        let service = try service("whisper.cpp", "http://127.0.0.1:8080"), draft = try WhisperServer().draft(.init(clip, language: "zh-CN"), for: service)
        let parts = try parts(draft)
        #expect(parts.map(\.head) == [file, field("language"), field("response_format")])
        #expect(parts[0].value == clip.wav() && parts[1].value == Data("zh".utf8) && parts[2].value == Data("json".utf8))
        #expect(draft.method == .post && draft.path == "inference" && draft.query.isEmpty && draft.headers.isEmpty && draft.fee == .byService && draft.timeout == .seconds(30))
        let signature = try WhisperServer().authentication(for: draft, service: service, secret: Secret("不该用到"), at: .now)
        #expect(signature.headers.isEmpty && signature.fields.isEmpty)
    }
    @Test("模型接口：多一个模型；地址没写版本才补；密钥放在鉴权头") func model() throws {
        for (address, path, fee) in [("https://asr.example.invalid", "v1/audio/transcriptions", ServiceFee.metered), ("https://asr.example.invalid/v1", "audio/transcriptions", .metered),
                                     ("http://localhost:9000", "v1/audio/transcriptions", .byService)] {
            let service = try service("model", address, model: "transcribe-1"), draft = try AudioTranscriptions().draft(.init(clip, language: "en-US"), for: service)
            let parts = try parts(draft)
            #expect(parts.map(\.head) == [file, field("model"), field("language"), field("response_format")])
            #expect(parts[0].value == clip.wav() && parts.dropFirst().map { String(decoding: $0.value, as: UTF8.self) } == ["transcribe-1", "en", "json"])
            #expect(draft.details == [ReviewRow("语言", "英语")])   // 模型由公共出口照配置写，不重复
            #expect(draft.path == path && draft.fee == fee && draft.headers.isEmpty, "\(address)")
            #expect(try AudioTranscriptions().authentication(for: draft, service: service, secret: Secret("k"), at: .now).headers == ["Authorization": "Bearer k"])
            #expect(try AudioTranscriptions().authentication(for: draft, service: service, secret: nil, at: .now).headers.isEmpty)
        }
        #expect(throws: ExternalError.unsuitable(.noModel)) { try AudioTranscriptions().draft(.init(clip, language: "zh-CN"), for: try service("model", "https://asr.example.invalid")) }
    }
    @Test("同一段重新生成逐字节相同；换了录音、语言或模型就不同") func stable() throws {
        let service = try service("model", "https://asr.example.invalid", model: "m"), adapter = AudioTranscriptions()
        let draft = try adapter.draft(.init(clip, language: "zh-CN"), for: service)
        #expect(try adapter.draft(.init(clip, language: "zh-CN"), for: service) == draft)
        #expect(try adapter.draft(.init(clip, language: "en-US"), for: service).body != draft.body)
        #expect(try adapter.draft(.init(AudioClip(samples: [1]), language: "zh-CN"), for: service).body != draft.body)
        var other = service; other.model = "n"
        #expect(try adapter.draft(.init(clip, language: "zh-CN"), for: other).body != draft.body)
    }
    @Test("确认框里的录音就是要发的那份，语言写的是真正发出的代码", arguments: [("zh-CN", "zh", "中文"), ("zh-TW", "zh", "中文"), ("yue-CN", "zh", "中文"), ("en-US", "en", "英语"), ("nb-NO", "no", "挪威语"), ("ja-JP", "ja", "日语")])
    func content(_ language: String, _ code: String, _ name: String) throws {
        let input = TranscriptionInput(clip, language: language), draft = try WhisperServer().draft(input, for: try service("whisper.cpp", "http://127.0.0.1:8080"))
        #expect(input.language == code && draft.details == [ReviewRow("模型", "由服务决定"), ReviewRow("语言", name)])
        guard case .audio(let audio) = draft.content else { Issue.record("应当是录音"); return }
        #expect(audio.data == clip.wav() && audio.seconds == 1 && audio.levels.count == 10 && audio.levels.allSatisfy { 0.7...0.9 ~= $0 })
    }
    @Test("安静处波形是平的") func quiet() {
        #expect(TranscriptionInput(AudioClip(samples: Array(repeating: 0, count: 1700)), language: "zh-CN").audio.levels == [0, 0])
        #expect(TranscriptionInput(AudioClip(samples: []), language: "zh-CN").audio.levels.isEmpty)
    }

    private func read(_ text: String) throws -> String {
        var reader = AudioTranscriptions().reader()
        for byte in Data(text.utf8) { _ = try reader.receive(Data([byte])) }
        return try reader.finish()
    }
    @Test("分段的换行：挨着中文、日文直接接上，别的文字都空一格", arguments: [
        ("привет\\nкак дела", "привет как дела"), ("안녕하세요\\n반갑습니다", "안녕하세요 반갑습니다"), ("ㅋㅋ\\n네", "ㅋㅋ 네"), ("allé\\nà Paris", "allé à Paris"), ("Hello \\n  there", "Hello there"),
        ("こんにちは\\nデータ", "こんにちはデータ"), ("データー\\nベース", "データーベース"), ("好，\\nOK\\n收到", "好，OK收到"), ("（一）\\n(二)", "（一）(二)")])
    func joins(_ text: String, _ joined: String) throws { #expect(try read(#"{"text":"\#(text)"}"#) == joined) }
    @Test("静音的段落丢掉，不当成说过的话；全是静音就是没有文字") func blank() throws {
        #expect(try read(#"{"text":" 你好。\n [BLANK_AUDIO]\n"}"#) == "你好。")
        #expect(try read(#"{"text":" [BLANK_AUDIO]\n Hello.\n [BLANK_AUDIO]\n Bye.\n"}"#) == "Hello. Bye.")
        #expect(try read(#"{"text":" [BLANK_AUDIO]\n [BLANK_AUDIO]\n"}"#) == "")
    }
    @Test("取 text，去掉首尾空白；分段的换行中文直接接上，西文留一格") func text() throws {
        #expect(try read(#"{"text":" 周四下午三点，\n测试环境的账号\n今晚发出来。\n","usage":{"seconds":3}}"#) == "周四下午三点，测试环境的账号今晚发出来。")
        #expect(try read(#"{"text":" Hello there.\n How are you?\nFine.\n"}"#) == "Hello there. How are you? Fine.")
        for silent in [#"{"text":""}"#, #"{"text":" \n"}"#, #"{"text":" [BLANK_AUDIO]\n"}"#] { #expect(try read(silent) == "", "\(silent)") }
    }
    @Test("不是约定的格式就算出错，不当成没听到") func malformed() {
        for bad in ["", "你好", "[]", #"{"error":"failed to read WAV file"}"#, #"{"text":null}"#, #"{"text":"断在一"#] { #expect(throws: ExternalError.badResponse, "\(bad)") { try read(bad) } }
    }
    @Test("状态码按公共分类") func status() {
        for (status, error) in [(401, ExternalError.unauthorized), (403, .forbidden), (429, .rateLimited), (500, .server(500)), (404, .server(404))] {
            #expect(AudioTranscriptions().failure(status: status, body: Data("录音里的话".utf8)) == error && WhisperServer().failure(status: status, body: Data()) == error)
        }
    }
}
