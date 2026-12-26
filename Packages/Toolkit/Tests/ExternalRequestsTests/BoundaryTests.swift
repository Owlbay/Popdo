import AppKit
import Contracts
@testable import ExternalRequests
import Foundation
import Testing
import ToolkitTestSupport

@MainActor @Suite(.timeLimit(.minutes(1))) struct 业务请求 {
    @Test func 确认一次恰好发一次_与确认框里看到的一致() async throws {
        let desk = try Desk()
        var partials: [String] = []
        let approval = try await desk.approve(desk.call())
        #expect(desk.sent == 0 && desk.services.secretReads == 0)   // 确认框开着时什么都没发，也没碰密钥
        let summary = try #require(desk.reviewer.asked.first)
        #expect(summary.title == "发送给 DeepL？" && summary.confirm == "发送" && summary.content == .text(Desk.text))
        #expect(summary.rows == [ReviewRow("地址", "api.example.invalid"), ReviewRow("模型", "m-1"), ReviewRow("指令", "译成简体中文"), ReviewRow("费用", "按用量计费")])
        #expect(try await desk.client.send(desk.call(), approval: approval) { partials.append($0) } == "拒绝访问")
        let request = try #require(desk.transport.requests.first)
        #expect(desk.sent == 1 && partials == ["拒绝访问"])
        #expect(request.url?.absoluteString == "https://api.example.invalid/v1/chat/completions" && request.httpMethod == "POST")
        #expect(request.httpBody.map { String(decoding: $0, as: UTF8.self) } == "m-1|cn|简体中文|Permission denied")
        #expect([Desk.text, "m-1", "简体中文"].allSatisfy(request.carries))
        // 除必要的鉴权外，不带应用、系统和用户语言这些没说过的东西。
        #expect(request.allHTTPHeaderFields == ["Authorization": "Bearer \(Desk.secret)", "Content-Type": "application/json", "User-Agent": "Popdo", "Accept-Language": "*"])
        #expect(!request.httpShouldHandleCookies)
        #expect(desk.ledger.entries().isEmpty && desk.center.runningCount == 0)
    }
    @Test func 取消或走另一条路_一次也不发() async throws {
        let desk = try Desk()
        desk.reviewer.choice = .cancel
        #expect(await failure { try await desk.approve(desk.call()) } == .cancelled)
        desk.reviewer.choice = .alternative
        guard case .alternative = try await desk.client.confirm(desk.call(alternative: "重录")) else { Issue.record("应当走另一条路"); return }
        #expect(desk.reviewer.asked.last?.alternative == "重录" && desk.sent == 0 && desk.services.secretReads == 0 && desk.records.isEmpty)
    }
    @Test func 一次确认不能用第二次() async throws {
        let desk = try Desk(), approval = try await desk.approve(desk.call())
        _ = try await desk.client.send(desk.call(), approval: approval)
        #expect(!approval.isValid)
        #expect(await failure { try await desk.client.send(desk.call(), approval: approval) } == .stale)
        #expect(desk.sent == 1)
    }
    @Test func 同一份确认同时用两次_只发出一次() async throws {
        let desk = try Desk(), approval = try await desk.approve(desk.call()), call = desk.call(), client = desk.client
        let tries = [Task { await failure { try await client.send(call, approval: approval) } }, Task { await failure { try await client.send(call, approval: approval) } }]
        let results = [await tries[0].value, await tries[1].value]
        #expect(results.contains(nil) && results.contains(.stale) && desk.sent == 1)
    }

    enum Change: CaseIterable { case host, port, path, account, credential, region, model, name, purpose, deleted }
    @Test(arguments: Change.allCases) func 确认之后服务变了就拒绝_改回来也不行(change: Change) async throws {
        let desk = try Desk(), approval = try await desk.approve(desk.call()), before = desk.service
        switch change {
        case .host, .port, .path:
            desk.service.endpoint = try ServiceEndpoint(["https://evil.invalid/v1", "https://api.example.invalid:8443/v1", "https://api.example.invalid/v2"][change == .host ? 0 : change == .port ? 1 : 2])
        case .account: desk.service.account = "app-2"
        case .credential: desk.service.credential?.version = 2
        case .region: desk.service.region = "us"
        case .model: desk.service.model = "m-2"
        case .name: desk.service.name = "别的"
        case .purpose: desk.service.purpose = .ocr
        case .deleted: desk.services.all = [:]
        }
        #expect(!approval.isValid)
        desk.service = before
        #expect(await failure { try await desk.client.send(desk.call(), approval: approval) } == .stale)
        #expect(desk.sent == 0 && desk.services.secretReads == 0)
    }
    @Test func 确认之后内容或参数变了就拒绝_这次确认也随之作废() async throws {
        let desk = try Desk(), source = ContentSource(), other = ContentSource(), version = source.current
        for changed in [desk.call("别的内容", following: version), desk.call(target: "日语", following: version), desk.call(model: "m-2", following: version),
                        desk.call(following: version, kind: .test), desk.call(following: other.current), desk.call()] {
            let approval = try await desk.approve(desk.call(following: version))
            #expect(await failure { try await desk.client.send(changed, approval: approval) } == .stale)
            #expect(await failure { try await desk.client.send(desk.call(following: version), approval: approval) } == .stale)
        }
        let approval = try await desk.approve(desk.call(following: version))
        source.advance()
        #expect(!approval.isValid)
        #expect(await failure { try await desk.client.send(desk.call(following: version), approval: approval) } == .stale)
        #expect(desk.sent == 0)
    }
    /// 不只靠通知：确认时、发送前、每收到一段都重新核对。
    @Test func 服务目录漏发通知也拦得住() async throws {
        let desk = try Desk(), before = desk.service, call = desk.call()
        desk.services.isSilent = true
        let approval = try await desk.approve(call)
        desk.service.account = "app-2"
        #expect(await failure { try await desk.client.send(call, approval: approval) } == .stale && desk.sent == 0)
        desk.service = before
        let again = try await desk.approve(call)
        desk.transport.script = .init([Data("data: 拒绝\n\n".utf8)], staysOpen: true)
        var partials: [String] = []
        let sending = Task { await failure { try await desk.client.send(call, approval: again) { partials.append($0) } } }
        #expect(await eventually { partials.count == 1 })
        desk.services.isSystemOnly = true
        desk.transport.push("data: 访问\n\n")
        #expect(await sending.value == .systemOnly && partials == ["拒绝"])
    }
    @Test func 等确认期间内容改了_点发送也不算数() async throws {
        let desk = try Desk(), source = ContentSource(), gate = Gate()
        desk.reviewer.open = gate
        let call = desk.call(following: source.current)
        let asking = Task { await failure { try await desk.approve(call) } }
        #expect(await eventually { gate.arrivals == 1 })
        source.advance()
        gate.open()
        #expect(await asking.value == .stale)
    }
    @Test func 临时换模型只影响这一次() async throws {
        let desk = try Desk(), call = desk.call(model: "m-9")
        _ = try await desk.client.send(call, approval: try await desk.approve(call))
        #expect(desk.reviewer.asked.last?.rows[1].value == "m-9" && desk.service.model == "m-1")
        #expect(desk.transport.requests.first?.httpBody.map { String(decoding: $0, as: UTF8.self) }?.hasPrefix("m-9|") == true)
    }
    @Test func 别的组件拿不走这次确认() async throws {
        let desk = try Desk(), approval = try await desk.approve(desk.call())
        let other = desk.center.client(for: Ledger().host)
        #expect(await failure { try await other.send(desk.call(), approval: approval) } == .stale && desk.sent == 0)
    }

    @Test(arguments: [301, 302, 307, 308]) func 重定向一律拒绝(status: Int) async throws {
        let desk = try Desk()
        desk.transport.script = .init(status: status, text: "data: 假结果\n\ndata: [DONE]\n\n")
        let approval = try await desk.approve(desk.call())
        #expect(await failure { try await desk.client.send(desk.call(), approval: approval) } == .redirected && desk.sent == 1)
    }
    @Test func 出错都不自动重发_也说得出是哪一类() async throws {
        let cases: [(FakeTransport.Script, ExternalError)] = [
            (.init(status: 401), .unauthorized), (.init(status: 403), .forbidden), (.init(status: 429), .rateLimited), (.init(status: 503), .server(503)),
            (.init(error: URLError(.timedOut), failsBeforeReply: true), .noReply(mayCharge: true)),
            (.init(error: URLError(.networkConnectionLost), failsBeforeReply: true), .noReply(mayCharge: true)),
            (.init(error: URLError(.notConnectedToInternet), failsBeforeReply: true), .offline), (.init(status: 402), .insufficientBalance),
            // 没有人取消，系统自己断的。
            (.init(error: URLError(.cancelled), failsBeforeReply: true), .noReply(mayCharge: true)),
            // 对方已经在回话，这时断网也不能说成没发出去。
            (.init([Data("data: 拒绝\n\n".utf8)], error: URLError(.notConnectedToInternet)), .noReply(mayCharge: true)),
            (.init([Data("data: 拒绝\n\n".utf8)], error: URLError(.cannotConnectToHost)), .noReply(mayCharge: true)),
            (.init([Data("data: 拒绝\n\n".utf8)], error: URLError(.cancelled)), .noReply(mayCharge: true)),
        ]
        for (script, expected) in cases {
            let desk = try Desk()
            desk.transport.script = script
            let approval = try await desk.approve(desk.call())
            #expect(await failure { try await desk.client.send(desk.call(), approval: approval) } == expected)
            #expect(desk.sent == 1 && !approval.isValid, "\(expected)")
        }
    }
    @Test func 自己取消的不算没收到回复() async throws {
        let desk = try Desk(), call = desk.call(), approval = try await desk.approve(call)
        desk.transport.script = .init([Data("data: 拒绝\n\n".utf8)], staysOpen: true)
        var partials = 0
        let sending = Task { await failure { try await desk.client.send(call, approval: approval) { _ in partials += 1 } } }
        #expect(await eventually { partials == 1 })
        sending.cancel()
        desk.transport.end(URLError(.cancelled))
        #expect(await sending.value == .cancelled && desk.sent == 1)
    }
    @Test func 回应太大就停() async throws {
        let desk = try Desk()
        desk.transport.script = .init(Array(repeating: Data(count: 1 << 20), count: 17))
        let approval = try await desk.approve(desk.call())
        #expect(await failure { try await desk.client.send(desk.call(), approval: approval) } == .badResponse)
    }
    /// 界面说停了，对方就不能还在往下发。
    @Test(arguments: Exit.allCases) func 不论怎样结束都断开连接(exit: Exit) async throws {
        let desk = try Desk(), source = ContentSource(), call = desk.call(following: source.current), approval = try await desk.approve(call)
        let first = switch exit { case .tooLarge: Data(count: 17 << 20); case .badFormat: Data("data: 坏的\n\n".utf8); case .longFailure: Data(count: 70_000); default: Data("data: 拒绝\n\n".utf8) }
        desk.transport.script = .init(status: exit == .longFailure ? 500 : exit == .redirected ? 307 : 200, [first], staysOpen: true)
        let sending = Task {
            await failure {
                try await desk.client.send(call, approval: approval) { _ in
                    switch exit { case .stale: source.advance(); case .systemOnly: desk.services.isSystemOnly = true; case .deleted: desk.services.all = [:]; default: break }
                    desk.transport.push(exit == .finished ? "data: [DONE]\n\n" : "data: 访问\n\n")
                    if exit == .finished { desk.transport.end() }
                }
            }
        }
        if exit == .cancelled { #expect(await eventually { desk.sent == 1 }); sending.cancel() }
        let expected: ExternalError? = switch exit {
        case .finished: nil
        case .stale: .stale
        case .systemOnly: .systemOnly
        case .deleted: .noService
        case .cancelled: .cancelled
        case .tooLarge, .badFormat: .badResponse
        case .longFailure: .server(500)
        case .redirected: .redirected
        }
        #expect(await sending.value == expected)
        #expect(await eventually { desk.transport.closed == 1 })
    }
    enum Exit: CaseIterable { case finished, stale, systemOnly, deleted, cancelled, tooLarge, badFormat, longFailure, redirected }
    @Test func 超过上限时不弹确认框() async throws {
        let desk = try Desk()
        #expect(await failure { try await desk.approve(desk.call(String(repeating: "长", count: 101))) } == .unsuitable(.other("101 / 100 字符")))
        #expect(desk.reviewer.asked.isEmpty)
    }
}

@MainActor @Suite struct 看到的就是要发的 {
    private let png = NSBitmapImageRep(cgImage: TestImage.make(width: 90, height: 40)).representation(using: .png, properties: [:])!
    private func ask(_ body: RequestBody, _ content: ReviewContent?, kind: ExternalCall<Fixed>.Kind = .business) async throws -> (Desk, ExternalError?) {
        let desk = try Desk(), draft = content.map { RequestDraft(body: body, content: $0) } ?? RequestDraft(body: body)
        let error = await failure { try await desk.approve(ExternalCall(Fixed(draft: draft), input: (), service: "s", kind: kind)) }
        #expect(desk.reviewer.asked.count == (error == nil ? 1 : 0))
        return (desk, error)
    }
    @Test(arguments: [ExternalCall<Fixed>.Kind.business, .test]) func 漏填内容不弹空白框(kind: ExternalCall<Fixed>.Kind) async throws {
        for content in [nil, .text(""), .text(" \n\u{3000}")] as [ReviewContent?] {
            #expect(try await ask(.data(Data("机密正文".utf8), contentType: "text/plain"), content, kind: kind).1 == .malformed)
        }
    }
    @Test func 图片和录音必须就是请求里的那份() async throws {
        let text = png.base64EncodedString(), sound = ReviewAudio(data: Data(0...255), seconds: 1, levels: [])
        #expect(text.contains("/") && sound.data.base64EncodedString().contains("/"))   // 斜杠在 JSON 里会被转义
        for content in [ReviewContent.image(png), .audio(sound)] {
            let data = if case .audio = content { sound.data } else { png }, encoded = data.base64EncodedString()
            let carrying: [RequestBody] = [
                .data(data, contentType: "image/png"),
                .data(Data("--分界\r\n".utf8) + data + Data("\r\n--分界--".utf8), contentType: "multipart/form-data"),
                .data(try JSONEncoder().encode(["url": "data:image/png;base64," + encoded]), contentType: "application/json"),
                .data(try JSONSerialization.data(withJSONObject: [encoded], options: .withoutEscapingSlashes), contentType: "application/json"),
                .form([FormField("lang", "zh"), FormField("image", encoded)]),
            ]
            for body in carrying { #expect(try await ask(body, content).1 == nil) }
            for body in [RequestBody.none, .data(Data(), contentType: "image/png"), .data(data.dropLast(), contentType: "image/png"), .form([FormField("image", "别的")])] {
                #expect(try await ask(body, content).1 == .malformed)
            }
        }
        #expect(try await ask(.data(Data("正文".utf8), contentType: "audio/wav"), .audio(ReviewAudio(data: Data(), seconds: 0, levels: []))).1 == .malformed)
    }
    /// 文字由各适配器的测试核对，这里核对用来核对的那把尺子。
    @Test func 文字对不上时查得出() throws {
        let words = "第一行 \"引号\"/斜杠\\\n第二行 a&b=c+d", url = URL(string: "https://a.invalid/v1")!
        var json = URLRequest(url: url)
        json.setValue("application/json", forHTTPHeaderField: "Content-Type")
        json.httpBody = try JSONSerialization.data(withJSONObject: ["model": "m", "messages": [["role": "user", "content": "翻译：" + words]]])
        #expect(json.carries(words) && json.carries("m") && !json.carries("完全不同") && !json.carries("messages"))
        let query = URLRequest(url: url.appending(queryItems: [URLQueryItem(name: "q", value: "好")]))
        #expect(query.carries("好") && !query.carries("q"))
    }
}

@MainActor @Suite struct 凭据与适配器 {
    @Test func 换了地址的旧密钥不取用也不发送() async throws {
        let desk = try Desk()
        desk.service.endpoint = try ServiceEndpoint("https://evil.invalid/v1")
        #expect(await failure { try await desk.approve(desk.call()) } == .unauthorized)
        #expect(await failure { try await desk.client.list(ExternalCall(Models(), input: (), service: "s")) } == .unauthorized)
        #expect(desk.reviewer.asked.isEmpty && desk.sent == 0 && desk.services.secretReads == 0)
    }
    @Test func 签名字段加进表单_特殊字符不串位() async throws {
        let desk = try Desk(), call = ExternalCall(Signed(), input: "a&to=en+b 好", service: "s")
        desk.transport.script = .init(text: "好")
        #expect(try await desk.client.send(call, approval: try await desk.approve(call)) == "好")
        let body = desk.transport.requests.first?.httpBody.map { String(decoding: $0, as: UTF8.self) }
        #expect(desk.transport.requests.first?.carries("a&to=en+b 好") == true)
        #expect(body == "q=a%26to%3Den%2Bb%20%E5%A5%BD&to=zh&app=app-1&time=1800000000&sign=s-sk-%E6%9C%BA%E5%AF%86")
    }
    @Test func 鉴权只能添加_改不了确认过的内容和去处() async throws {
        let desk = try Desk()
        for adapter in [Signed(extra: [FormField("q", "换掉")]), Signed(extraHeaders: ["Host": "evil.invalid"]), Signed(extraHeaders: ["content-type": "x"]), Signed(extraHeaders: ["X-A": "1\r\nX-B: 2"])] {
            let call = ExternalCall(adapter, input: "原文", service: "s"), approval = try await desk.approve(call)
            #expect(await failure { try await desk.client.send(call, approval: approval) } == .malformed)
        }
        for headers in [["Authorization": "x"], ["host": "evil.invalid"], ["Cookie": "x"], ["X-A": "1\n2"]] {
            #expect(await failure { try await desk.approve(ExternalCall(Chat(headers: headers), input: .init(text: "x"), service: "s")) } == .malformed)
        }
        #expect(await failure { try await desk.approve(ExternalCall(Chat(path: "../x"), input: .init(text: "x"), service: "s")) } == .malformed)
        #expect(desk.sent == 0)
    }
    @Test func 日志没有正文_地址_密钥与返回内容() async throws {
        let desk = try Desk(), approval = try await desk.approve(desk.call())
        _ = try await desk.client.send(desk.call(), approval: approval)
        desk.transport.script = .init(status: 500, text: "内部错误 Permission denied")
        let again = try await desk.approve(desk.call())
        _ = await failure { try await desk.client.send(desk.call(), approval: again) }
        desk.transport.script = .init(error: URLError(.timedOut, userInfo: [NSURLErrorFailingURLStringErrorKey: "https://api.example.invalid"]), failsBeforeReply: true)
        _ = await failure { try await desk.client.list(ExternalCall(Models(), input: (), service: "s")) }
        #expect(desk.records.map(\.outcome) == ["ok", "server", "noReply"] && desk.records.map(\.kind) == [.business, .business, .list] && desk.records.allSatisfy(\.isSent))
        #expect(desk.records[0].sentBytes == desk.transport.requests[0].httpBody?.count && desk.records[0].receivedBytes > 0)
        let text = desk.records.map { String(reflecting: $0) }.joined()
        for word in [Desk.text, "拒绝", "example", "sk-", "机密", "app-1", "m-1", "DeepL", "内部"] { #expect(!text.contains(word), "\(word)") }
    }
    /// 图片与录音各发两次：一次成功，一次对方报错并把收到的原样退回来。
    @Test func 日志没有图片与录音的内容和文件名() async throws {
        let desk = try Desk(), png = NSBitmapImageRep(cgImage: TestImage.make()).representation(using: .png, properties: [:])!
        let wav = Data("RIFF".utf8) + Data((0..<4000).map { UInt8(truncatingIfNeeded: $0 &* 37) })
        let inputs: [(name: String, content: ReviewContent, data: Data)] = [("截图-合同.png", .image(png), png), ("录音-周四.wav", .audio(ReviewAudio(data: wav, seconds: 1, levels: [0.5])), wav)]
        for (name, content, data) in inputs {
            for body in [Data("filename=\"\(name)\"\r\n\r\n".utf8) + data, Data(#"{"name":"\#(name)","file":"\#(data.base64EncodedString())"}"#.utf8)] {
                let call = ExternalCall(Fixed(draft: RequestDraft(body: .data(body, contentType: "multipart/form-data"), content: content)), input: (), service: "s")
                desk.transport.script = .init(text: "收到 \(name)")
                _ = try await desk.client.send(call, approval: try await desk.approve(call))
                desk.transport.script = .init(status: 500, [body])
                let again = try await desk.approve(call)
                #expect(await failure { try await desk.client.send(call, approval: again) } == .server(500))
                #expect(desk.transport.requests.last?.httpBody == body)
            }
        }
        #expect(desk.records.map(\.outcome) == Array(repeating: ["ok", "server"], count: 4).flatMap(\.self) && desk.records.allSatisfy { $0.isSent && $0.sentBytes > 0 })
        let kept = desk.records.reduce(Data()) { $0 + contents($1) }
        #expect(kept.range(of: Data("server".utf8)) != nil)   // 确实翻得到字段里的字
        for (name, _, data) in inputs {
            for part in [data.prefix(8), data.suffix(24)] {
                #expect(kept.range(of: part) == nil && kept.range(of: Data(Data(part).base64EncodedString().prefix(8).utf8)) == nil)
            }
            #expect(kept.range(of: Data(name.utf8)) == nil && kept.range(of: Data(name.suffix(6).utf8)) == nil)
        }
    }
    /// 一个值里能翻到的全部字与字节。直接打印会把 `Data` 写成「几个字节」，藏在里面的内容看不出来。
    private func contents(_ value: Any) -> Data {
        switch value {
        case let data as Data: data
        case let text as String: Data(text.utf8)
        case let bytes as [UInt8]: Data(bytes)
        default:
            Mirror(reflecting: value).children.map(\.value).reduce(Data()) { $0 + contents($1) }
        }
    }
}

@MainActor @Suite struct 列表与测试 {
    @Test func 获取列表只带鉴权_不弹确认() async throws {
        let desk = try Desk()
        desk.transport.script = .init(text: #"["m-1","m-2"]"#)
        #expect(try await desk.client.list(ExternalCall(Models(), input: (), service: "s")) == ["m-1", "m-2"])
        let request = try #require(desk.transport.requests.first)
        #expect(desk.sent == 1 && request.httpMethod == "GET" && request.httpBody == nil && request.url?.absoluteString == "https://api.example.invalid/v1/models")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Desk.secret)" && desk.reviewer.asked.isEmpty)
    }
    @Test func 列表请求夹带不了内容() async throws {
        let desk = try Desk()
        for draft in [RequestDraft(.post, path: "models"), RequestDraft(.get, body: .form([FormField("q", "正文")])), RequestDraft(.get, query: [URLQueryItem(name: "q", value: "正文")]), RequestDraft(.get, headers: ["X-Text": "正文"])] {
            #expect(await failure { try await desk.client.list(ExternalCall(Models(draft: draft), input: (), service: "s")) } == .malformed)
        }
        #expect(desk.sent == 0)
    }
    @Test func 测试也要确认_不能当业务的确认用() async throws {
        let desk = try Desk(), test = desk.call("Hello, world.", kind: .test)
        let approval = try await desk.approve(test)
        #expect(desk.reviewer.asked.first?.title == "测试 DeepL？" && desk.reviewer.asked.first?.confirm == "测试")
        #expect(await failure { try await desk.client.send(desk.call("Hello, world."), approval: approval) } == .stale && desk.sent == 0)
        _ = try await desk.client.send(test, approval: try await desk.approve(test))
        #expect(desk.sent == 1 && desk.records.last?.kind == .test)
    }
    @Test func 解不开的列表报格式不对() async throws {
        let desk = try Desk()
        desk.transport.script = .init(text: "<html>")
        #expect(await failure { try await desk.client.list(ExternalCall(Models(), input: (), service: "s")) } == .badResponse)
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct 只用系统自带 {
    @Test(arguments: ["https://api.example.invalid/v1", "http://127.0.0.1:11434", "http://localhost:8080"]) func 业务_列表_测试都是零请求_本机也不行(address: String) async throws {
        let desk = try Desk(address)
        desk.services.isSystemOnly = true
        #expect(await failure { try await desk.approve(desk.call()) } == .systemOnly)
        #expect(await failure { try await desk.approve(desk.call(kind: .test)) } == .systemOnly)
        #expect(await failure { try await desk.client.list(ExternalCall(Models(), input: (), service: "s")) } == .systemOnly)
        #expect(desk.sent == 0 && desk.reviewer.asked.isEmpty && desk.services.secretReads == 0)
    }
    @Test func 确认框开着时打开_框自己收起() async throws {
        let desk = try Desk(), gate = Gate(), call = desk.call()
        desk.reviewer.open = gate
        let asking = Task { await failure { try await desk.approve(call) } }
        #expect(await eventually { gate.arrivals == 1 })
        #expect(desk.center.runningCount == 0)
        desk.services.isSystemOnly = true
        desk.services.isSystemOnly = false
        #expect(await asking.value == .systemOnly)
        #expect(await eventually { desk.reviewer.dismissed == 1 })
        #expect(desk.sent == 0 && desk.ledger.entries().isEmpty)
    }
    @Test func 确认之后打开又关掉_旧确认仍作废() async throws {
        let desk = try Desk(), approval = try await desk.approve(desk.call())
        desk.services.isSystemOnly = true
        desk.services.isSystemOnly = false
        #expect(!approval.isValid)
        #expect(await failure { try await desk.client.send(desk.call(), approval: approval) } == .stale && desk.sent == 0)
    }
    @Test func 正在读钥匙串时打开_不会发出() async throws {
        let desk = try Desk(), gate = Gate(), call = desk.call(), approval = try await desk.approve(call)
        desk.services.keychain = gate
        let sending = Task { await failure { try await desk.client.send(call, approval: approval) } }
        #expect(await eventually { gate.arrivals == 1 })
        desk.services.isSystemOnly = true
        desk.services.isSystemOnly = false
        #expect(await sending.value == .systemOnly)
        gate.open()
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.sent == 0 && desk.records.map(\.isSent) == [false])
    }
    @Test(arguments: [ExternalCall<Chat>.Kind.business, .test]) func 流式返回中打开_只有一个终态_迟到片段不写回(kind: ExternalCall<Chat>.Kind) async throws {
        let desk = try Desk(), call = desk.call(kind: kind), approval = try await desk.approve(call)
        desk.transport.script = .init([Data("data: 拒绝\n\n".utf8)], staysOpen: true)
        var partials: [String] = [], ends = 0
        let sending = Task { let error = await failure { try await desk.client.send(call, approval: approval) { partials.append($0) } }; ends += 1; return error }
        #expect(await eventually { partials == ["拒绝"] })
        #expect(desk.center.runningCount == 1 && desk.ledger.entries().map(\.label) == ["外接请求"])
        desk.services.isSystemOnly = true
        desk.transport.push("data: 访问\n\ndata: [DONE]\n\n")
        #expect(await sending.value == .systemOnly)
        desk.services.isSystemOnly = false
        desk.transport.push("data: 更多\n\n"); desk.transport.end()
        for _ in 0..<50 { await Task.yield() }
        #expect(partials == ["拒绝"] && ends == 1 && desk.sent == 1 && desk.center.runningCount == 0 && desk.ledger.entries().isEmpty)
        #expect(desk.records.map(\.outcome) == ["systemOnly"])
    }
    @Test func 获取列表时打开_结果丢弃() async throws {
        let desk = try Desk()
        desk.transport.script = .init([Data("[".utf8)], staysOpen: true)
        let listing = Task { await failure { try await desk.client.list(ExternalCall(Models(), input: (), service: "s")) } }
        #expect(await eventually { desk.sent == 1 })
        desk.services.isSystemOnly = true
        desk.transport.push("]"); desk.transport.end()
        #expect(await listing.value == .systemOnly && desk.sent == 1)
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct 取消与断流 {
    /// 停在已收到第一段的请求。
    private func streaming(_ desk: Desk, following version: ContentVersion? = nil, partial: @escaping @MainActor (String) -> Void) async throws -> Task<ExternalError?, Never> {
        desk.transport.script = .init([Data("data: 拒绝\n\n".utf8)], staysOpen: true)
        let call = desk.call(following: version), approval = try await desk.approve(call)
        return Task { await failure { try await desk.client.send(call, approval: approval, partial: partial) } }
    }
    @Test func 取消后立刻返回_对方不理会取消也一样() async throws {
        let desk = try Desk()
        var partials: [String] = []
        let sending = try await streaming(desk) { partials.append($0) }
        #expect(await eventually { partials.count == 1 })
        sending.cancel()
        desk.transport.push("data: 访问\n\n")
        #expect(await sending.value == .cancelled)
        desk.transport.push("data: 更多\n\ndata: [DONE]\n\n"); desk.transport.end()
        for _ in 0..<50 { await Task.yield() }
        #expect(partials == ["拒绝"] && desk.sent == 1 && desk.records.map(\.outcome) == ["cancelled"] && desk.ledger.entries().isEmpty)
    }
    @Test func 断流时已收到的保留_不当成完整结果() async throws {
        for error in [URLError(.networkConnectionLost), nil] {   // 连接出错，或没有结束标记就正常关闭
            let desk = try Desk()
            var partials: [String] = []
            let sending = try await streaming(desk) { partials.append($0) }
            #expect(await eventually { partials.count == 1 })
            desk.transport.end(error)
            #expect(await sending.value == .noReply(mayCharge: true))
            #expect(partials == ["拒绝"] && desk.sent == 1)
        }
    }
    @Test func 处理中改了原文_旧译文不写回() async throws {
        let desk = try Desk(), source = ContentSource()
        var partials: [String] = []
        let sending = try await streaming(desk, following: source.current) { partials.append($0) }
        #expect(await eventually { partials.count == 1 })
        source.advance()
        desk.transport.push("data: 访问\n\ndata: [DONE]\n\n"); desk.transport.end()
        #expect(await sending.value == .stale && partials == ["拒绝"])
    }
    @Test func 处理中删掉或换掉服务就停_只改名照常() async throws {
        for change in 0..<3 {
            let desk = try Desk()
            var partials: [String] = []
            let sending = try await streaming(desk) { partials.append($0) }
            #expect(await eventually { partials.count == 1 })
            switch change { case 0: desk.services.all = [:]; case 1: desk.service.credential?.version = 2; default: desk.service.name = "新名字" }
            desk.transport.push("data: 访问\n\ndata: [DONE]\n\n"); desk.transport.end()
            #expect(await sending.value == [.noService, .stale, nil][change])
            #expect(partials.last == (change == 2 ? "拒绝访问" : "拒绝"))
        }
    }
    @Test func 还没开始就已取消_什么都不做() async throws {
        let desk = try Desk(), call = desk.call(), approval = try await desk.approve(call)
        let sending = Task { withUnsafeCurrentTask { $0?.cancel() }; return await failure { try await desk.client.send(call, approval: approval) } }
        #expect(await sending.value == .cancelled && desk.sent == 0)
    }
}

/// 真实路由与运行时里的一个翻译组件，也是业务组件调用发送边界的样板。
@MainActor final class Translator: Component {
    static var partials: [String] = [], instances = 0
    nonisolated static let manifest = ComponentManifest(id: "demo.translate", title: "翻译", enabledByDefault: true, actions: [
        ActionDescriptor(id: "demo.go", title: "翻译", accepts: [.text], requires: [Capability.external.id], effects: [.sendsNetwork]),
    ])
    private let external: ExternalClient
    init(context: ComponentContext) throws(ActionError) { external = try context.service(.external); Self.instances += 1 }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        guard case .text(let text) = call.input else { throw .notAccepted }
        let request = ExternalCall(Chat(), input: .init(text: text), service: "s", following: call.version)
        do throws(ExternalError) {
            guard case .approved(let approval) = try await external.confirm(request) else { return .empty }
            return .text(try await external.send(request, approval: approval) { Self.partials.append($0) })
        } catch { throw error.actionError(service: "DeepL", purpose: .translate) }
    }
    func shutdown() async throws(ActionError) {}
}
@MainActor @Suite(.serialized) struct 组件里使用 {
    @Test func 从动作一路走到结果_失败带着说法() async throws {
        let desk = try Desk(), bench = Bench(Translator.self)
        bench.addExternal(desk.services, transport: desk.transport, reviewer: desk.reviewer)
        guard case .text("拒绝访问") = try await bench.run("demo.go", input: .text(Desk.text)) else { Issue.record("没有译文"); return }
        desk.transport.script = .init(status: 401)
        await #expect(throws: ActionError.failed(.external, "DeepL 不接受这个密钥")) { try await bench.run("demo.go", input: .text(Desk.text)) }
        desk.services.isSystemOnly = true
        await #expect(throws: ActionError.needsSetup("已设为只用系统自带")) { try await bench.run("demo.go", input: .text(Desk.text)) }
        #expect(desk.sent == 2)
    }
    @Test func 请求途中停用组件_放得干净_迟到的不写回() async throws {
        Translator.partials = []
        let desk = try Desk(), bench = Bench(Translator.self)
        bench.addExternal(desk.services, transport: desk.transport, reviewer: desk.reviewer)
        desk.transport.script = .init([Data("data: 拒绝\n\n".utf8)], staysOpen: true)
        let running = Task { try? await bench.run("demo.go", input: .text(Desk.text)) }
        #expect(await eventually { Translator.partials == ["拒绝"] })
        try await bench.runtime.disable(["demo.translate"])
        desk.transport.push("data: 访问\n\ndata: [DONE]\n\n"); desk.transport.end()
        _ = await running.value
        #expect(Translator.partials == ["拒绝"] && bench.ledger.entries().isEmpty && desk.sent == 1)
    }
}
