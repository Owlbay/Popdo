import Contracts
import ExternalRequests
import Foundation
import Providers
import SpeechCommon
@testable import SpeechDictation
@testable import SpeechExternal
import Testing
import ToolkitTestSupport

/// 从按下听写到拿到文字，看最终发出去的是什么、发了几次。
@MainActor @Suite("外接转写：整条路") struct FlowTests {
    private let audio = AudioClip(samples: Array(repeating: 8000, count: 16_000)).wav()

    @Test("收音中、停下后、确认前都不发；确认后恰好一次，里面只有录音与必要参数") func once() async throws {
        let desk = try await Desk()
        for (id, name, address, rows) in [(desk.cloud, "云端转写", "https://asr.example.invalid/v1/audio/transcriptions", ["asr.example.invalid", "transcribe-1", "中文", "32 KB", "按用量计费"]),
                                          (desk.whisper, "whisper.cpp", "http://127.0.0.1:8080/inference", ["127.0.0.1:8080，可能再转发到别处", "由服务决定", "中文", "32 KB", "由服务决定"])] {
            try desk.providers.setPreferred(id, for: .transcribe)
            let before = desk.requests.count, gate = Gate()
            desk.reviewer.open = gate
            let task = try await desk.listen()
            #expect(desk.requests.count == before && desk.asked.count == before && desk.held == ["听写录音", "麦克风"])
            desk.send(.stop)
            #expect(await eventually { gate.arrivals == 1 })
            #expect(desk.requests.count == before && desk.state.strip == .none && !desk.held.contains("麦克风"))
            let summary = try #require(desk.asked.last)
            #expect(summary.rows.map(\.title) == ["地址", "模型", "语言", "大小", "费用"])
            #expect(summary.title == "发送录音给\(name.first!.isASCII ? " " : "")\(name)？" && summary.rows.map(\.value) == rows && summary.alternative == "重录" && !summary.isTest)
            guard case .audio(let shown) = summary.content else { Issue.record("应当能试听"); return }
            #expect(shown.data == audio && shown.seconds == 1)

            gate.open()
            #expect(try await task.value.get().kind == .empty)
            #expect(desk.state.review?.text == "周四下午三点交付" && desk.requests.count == before + 1 && desk.held.isEmpty)
            let request = try #require(desk.requests.last), body = try #require(request.httpBody)
            #expect(request.url?.absoluteString == address && request.httpMethod == "POST" && body.range(of: audio) != nil)
            #expect(request.value(forHTTPHeaderField: "Authorization") == (id == desk.cloud ? "Bearer \(Desk.key)" : nil))
            #expect(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
            // 录音以外的部分不得带出用户的路径、名字与电脑名。
            let words = String(decoding: body, as: UTF8.self) + (request.allHTTPHeaderFields ?? [:]).description
            for secret in [NSHomeDirectory(), NSUserName(), NSFullUserName(), "/Users", ProcessInfo.processInfo.hostName, "听写"] where !secret.isEmpty { #expect(!words.contains(secret), "\(secret)") }
            desk.send(.discard)
        }
        #expect(desk.transport.closed == desk.transport.requests.count)
    }

    @Test("收音中取消、确认框里取消、等确认时从菜单取消：都不发，录音放掉") func cancel() async throws {
        for way in 0..<3 {
            let desk = try await Desk()
            if way == 1 { desk.reviewer.choice = .cancel } else { desk.reviewer.open = Gate() }
            let task = try await desk.listen()
            if way == 0 { desk.send(.cancel) } else { desk.send(.stop) }
            if way == 2 {
                #expect(await eventually { desk.asked.count == 1 })
                desk.bench.router.cancel(try #require(desk.bench.router.sessions.first?.id))
            }
            #expect(await task.value == .failure(.cancelled), "\(way)")
            #expect(await eventually { desk.held.isEmpty && (way != 2 || desk.reviewer.dismissed == 1) })
            #expect(desk.requests.isEmpty && desk.state.isEmpty && desk.asked.count == (way == 0 ? 0 : 1))
        }
    }

    @Test("没收到完整结果：不自动重发，录音留着；重新发送要再确认，发的还是同一段") func resend() async throws {
        for (isCloud, title, detail) in [(true, "没收到结果", "可能已计费"), (false, "没收到完整结果", "服务可能已处理过")] {
            let desk = try await Desk()
            try desk.providers.setPreferred(isCloud ? desk.cloud : desk.whisper, for: .transcribe)
            desk.transport.script = .init([Data(#"{"text":"周四"#.utf8)], error: URLError(.networkConnectionLost))
            try await desk.listen()
            desk.send(.stop)
            #expect(await eventually { desk.tip != nil && desk.isIdle })
            #expect(desk.tip == .failed(title: title, detail: detail, canResend: true) && desk.tip?.button == "重新发送…")
            #expect(desk.requests.count == 1 && desk.held == ["听写录音"] && desk.state.review == nil)

            desk.transport.script = Desk.said
            desk.send(.act)
            #expect(await eventually { desk.state.review?.text == "周四下午三点交付" })
            #expect(desk.asked.count == 2 && desk.requests.count == 2 && desk.requests[0].httpBody == desk.requests[1].httpBody && desk.captures.count == 1 && desk.held.isEmpty)
        }
    }
    @Test("被拒绝、限流、连不上也留着录音；关掉提示就放") func refused() async throws {
        let desk = try await Desk()
        for (script, text) in [(FakeTransport.Script(status: 401, text: ""), "云端转写不接受这个密钥"), (.init(status: 429, text: ""), "云端转写请求太频繁"), (.init(status: 500, text: ""), "云端转写出错（500）"),
                               (.init(text: "你好"), "云端转写出错（返回格式不对）"), (.init(error: URLError(.cannotConnectToHost), failsBeforeReply: true), "云端转写连不上")] {
            desk.transport.script = script
            let before = desk.requests.count
            try await desk.listen()
            desk.send(.stop)
            #expect(await eventually { desk.tip == .failed(title: text, detail: nil, canResend: true) && desk.isIdle }, "\(text)")
            #expect(desk.requests.count == before + 1 && desk.held == ["听写录音"])
            desk.send(.dismiss)
            #expect(desk.held.isEmpty)
        }
    }
    @Test("太静的不弹确认框；对方说没有文字，就是没听到声音，录音放掉") func silence() async throws {
        let desk = try await Desk()
        try await desk.listen(50)
        desk.send(.stop)
        #expect(await eventually { desk.tip == .noSound && desk.isIdle })
        #expect(desk.asked.isEmpty && desk.requests.isEmpty)
        desk.transport.script = .init(text: #"{"text":""}"#)
        try await desk.listen()
        desk.send(.stop)
        #expect(await eventually { desk.requests.count == 1 && desk.tip == .noSound && desk.isIdle })
        #expect(desk.held.isEmpty && desk.tip?.button == "重录")
    }
    @Test("收音被打断的录音由用户点了才发；对方说没有文字也要告诉他") func interrupted() async throws {
        let desk = try await Desk()
        desk.transport.script = .init(text: #"{"text":" [BLANK_AUDIO]\n"}"#)
        try await desk.listen()
        desk.bench.events.send(.locked)
        #expect(await eventually { desk.tip == .unsent(.locked) && desk.isIdle })
        #expect(desk.asked.isEmpty && desk.held == ["听写录音"])
        desk.send(.act)
        #expect(await eventually { desk.tip == .noSound && desk.isIdle })
        #expect(desk.asked.count == 1 && desk.requests.count == 1 && desk.held.isEmpty && desk.tip?.button == "重录")
    }
    @Test("确认框里点「重录」：这一段不发，重新收音") func rerecord() async throws {
        let desk = try await Desk()
        desk.reviewer.choice = .alternative
        try await desk.listen()
        desk.send(.stop)
        #expect(await eventually { desk.captures.count == 2 && desk.captures[1].samples != nil })
        #expect(desk.requests.isEmpty)
        desk.send(.cancel)
        #expect(await eventually { desk.isIdle && desk.held.isEmpty })
    }

    @Test("不点翻译什么都不送；点了只送改过的文字，不再发录音") func translate() async throws {
        let desk = try await Desk()
        try await desk.listen()
        desk.send(.stop)
        #expect(await eventually { desk.state.review != nil && desk.isIdle })
        #expect(desk.handoff.sent.isEmpty)
        desk.send(.edit("周四下午四点交付"))
        desk.send(.translate)
        #expect(await eventually { desk.handoff.sent.count == 1 })
        guard case .text(let text) = desk.handoff.sent[0] else { Issue.record("应当是文字"); return }
        #expect(text == "周四下午四点交付" && desk.requests.count == 1 && desk.asked.count == 1)
    }

    @Test("等确认、等结果时换服务：旧的断开，用新的重新确认；迟到的不显示") func switches() async throws {
        for isSending in [false, true] {
            let desk = try await Desk(), gate = Gate()
            if isSending { desk.transport.script = .init(staysOpen: true) } else { desk.reviewer.open = gate }
            try await desk.listen()
            desk.send(.stop)
            #expect(await eventually { isSending ? desk.requests.count == 1 : gate.arrivals == 1 })
            desk.reviewer.open = nil
            desk.transport.script = .init(text: #"{"text":"本机听到的"}"#)
            try desk.providers.setPreferred(desk.whisper, for: .transcribe)
            #expect(await eventually { desk.state.review?.text == "本机听到的" && desk.isIdle })
            desk.transport.push(#"{"text":"旧的"}"#); desk.transport.end()
            #expect(await eventually { desk.transport.closed == desk.transport.requests.count })
            #expect(desk.requests.map { $0.url?.host() } == (isSending ? ["asr.example.invalid", "127.0.0.1"] : ["127.0.0.1"]) && desk.asked.count == 2)
            #expect(desk.state.review?.text == "本机听到的" && desk.held.isEmpty)
        }
    }
    @Test("等结果时换模型、改地址、删服务：旧结果作废，录音留着，不自动再发") func changes() async throws {
        for way in 0..<3 {
            let desk = try await Desk()
            desk.transport.script = .init(staysOpen: true)
            try await desk.listen()
            desk.send(.stop)
            #expect(await eventually { desk.requests.count == 1 })
            switch way {
            case 0: try await desk.edit(desk.cloud) { $0.values[.model] = "transcribe-2" }
            case 1: try await desk.edit(desk.cloud) { $0.values[.address] = "https://other.example.invalid"; $0.secret = Secret("k2") }
            default: try await desk.providers.remove(desk.cloud)
            }
            desk.transport.push(#"{"text":"旧的"}"#); desk.transport.end()
            #expect(await eventually { desk.tip == .failed(title: way == 2 ? "服务已删除" : "内容或服务变了", detail: nil, canResend: true) && desk.isIdle }, "\(way)")
            #expect(desk.state.review == nil && desk.requests.count == 1 && desk.held == ["听写录音"])
            if way == 2 {
                // 没有服务可发：去添加的时候录音还在，回来能接着发。
                desk.send(.act)
                #expect(await eventually { desk.tip == .noService && desk.isIdle })
                #expect(desk.held == ["听写录音"] && desk.bench.fakes.reveal.targets.isEmpty)
                desk.send(.act)
                #expect(desk.bench.fakes.reveal.targets == [.services(purpose: "transcribe")])
                #expect(desk.tip == .failed(title: "没有转写出来", detail: nil, canResend: true) && desk.held == ["听写录音"] && desk.requests.count == 1)
                try desk.providers.setPreferred(desk.whisper, for: .transcribe)
                desk.transport.script = Desk.said
                desk.send(.act)
                #expect(await eventually { desk.state.review?.text == "周四下午三点交付" && desk.isIdle })
                #expect(desk.requests.count == 2 && desk.requests[1].httpBody?.range(of: audio) != nil && desk.captures.count == 1 && desk.held.isEmpty)
                continue
            }
            // 新的模型、新的地址都没测过，重新发送也不许发，录音仍留着。
            desk.send(.act)
            #expect(await eventually { desk.tip == .failed(title: "云端转写", detail: "要先测试", canResend: true) && desk.isIdle })
            #expect(desk.asked.count == 1 && desk.requests.count == 1 && desk.held == ["听写录音"])
        }
    }
    @Test("打开「只用系统自带」：等确认的收起，在途的断开，同一段改由系统识别") func systemOnly() async throws {
        for isSending in [false, true] {
            let desk = try await Desk(), gate = Gate()
            if isSending { desk.transport.script = .init(staysOpen: true) } else { desk.reviewer.open = gate }
            try await desk.listen()
            desk.send(.stop)
            #expect(await eventually { isSending ? desk.requests.count == 1 : gate.arrivals == 1 })
            desk.providers.setSystemOnly(true)
            #expect(await eventually { desk.state.review?.text == "系统听到的" && desk.isIdle })
            desk.transport.end()
            #expect(await eventually { desk.transport.closed == desk.transport.requests.count })
            #expect(desk.requests.count == (isSending ? 1 : 0) && desk.engine.begun == 1 && desk.held.isEmpty)
        }
    }
    @Test("等确认、等结果、留着没发成的录音时关闭功能：录音放掉，请求断开，迟到的不管") func disable() async throws {
        for way in 0..<3 {
            let desk = try await Desk()
            switch way {
            case 0: desk.reviewer.open = Gate()
            case 1: desk.transport.script = .init(staysOpen: true)
            default: desk.transport.script = .init(status: 500, text: "")
            }
            try await desk.listen()
            desk.send(.stop)
            #expect(await eventually { way == 0 ? desk.asked.count == 1 : way == 1 ? desk.requests.count == 1 : desk.tip != nil && desk.isIdle })
            #expect(desk.held.contains("听写录音"))
            try await desk.bench.runtime.disable([DictationComponent.manifest.id])
            #expect(desk.held.isEmpty, "\(way)：\(desk.held)")
            desk.transport.end()
            #expect(await eventually { desk.transport.closed == desk.transport.requests.count })
            #expect(desk.requests.count == (way == 0 ? 0 : 1) && desk.component == nil)
        }
    }
}
