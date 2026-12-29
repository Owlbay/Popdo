import Contracts
import ExternalRequests
import Foundation
import Providers
import Testing
import ToolkitTestSupport
@testable import TranslateAPI
import TranslateCommon
@testable import TranslatePanel
import TranslateTestSupport

@MainActor @Suite(.timeLimit(.minutes(1))) struct 翻译接口 {
    static func output(_ parts: [String], from: LanguageID? = "en") -> TranslationEvent {
        .finished(TranslationOutput(text: parts.map { "译\($0)" }.joined(separator: "\n"), segments: parts.map { "译\($0)" }, from: from))
    }

    // MARK: 确认与发送

    @Test("没有任何真实厂商，测试厂商照样走完面板：待发送、确认、出译文、能复制") func panel() async throws {
        let desk = try await APIDesk(), model = desk.open()
        #expect(await eventually { model.phase == .waiting(.confirm) })
        #expect(model.notice == PanelNotice(lead: .symbol("server.rack"), text: "测试厂商", buttons: [.send]) && desk.sent.isEmpty && desk.asked.isEmpty)
        model.press(.send)
        #expect(await eventually { model.phase == .done(TranslationOutput(text: "译Login failed: incorrect password\n译Permission denied (publickey)", segments: APIDesk.parts.map { "译\($0)" }, from: "en")) })
        model.copy()
        #expect(await eventually { desk.kit.clipboard.texts.count == 1 })
        #expect(desk.sent.count == 1 && desk.asked.count == 1)
    }
    @Test("取消确认框一个请求都不发，回到待发送；确认后恰好发一次") func confirm() async throws {
        let desk = try await APIDesk(), log = try desk.start()
        #expect(await log.reaches(.detected("en"), .waiting(.confirm)))
        desk.reviewer.choice = .cancel
        log.run.proceed()
        #expect(await log.reaches(.detected("en"), .waiting(.confirm), .waiting(.confirm)))
        #expect(desk.sent.isEmpty && desk.asked.count == 1 && desk.stage.asides == 1 && desk.stage.returns == 1)
        desk.reviewer.choice = .confirm
        log.run.proceed()
        #expect(await log.reaches(.detected("en"), .waiting(.confirm), .waiting(.confirm), .working(.sending), Self.output(APIDesk.parts)))
        #expect(desk.sent.count == 1 && desk.asked.count == 2)
        #expect(await eventually { desk.bench.ledger.entries().isEmpty })
    }
    @Test("请求只有原文与语向；自动时不带源语言；密钥只在鉴权头") func body() async throws {
        let desk = try await APIDesk(), log = try await desk.sending(), named = try await desk.sending(from: "en")
        #expect(await eventually { log.isOver && named.isOver })
        let bodies = try desk.sent.map { try #require(try JSONSerialization.jsonObject(with: $0.httpBody ?? Data()) as? NSDictionary) }
        #expect(bodies == [["text": APIDesk.parts, "to": "zh-Hans"], ["text": APIDesk.parts, "to": "zh-Hans", "from": "en"]] as [NSDictionary])
        for request in desk.sent {
            #expect(request.url?.absoluteString == "https://api.example.invalid/translate" && request.httpMethod == "POST" && request.value(forHTTPHeaderField: "X-Key") == APIDesk.key)
            #expect(!request.carries(APIDesk.key) && APIDesk.parts.allSatisfy(request.carries))
        }
        #expect(!"\(desk.asked)".contains(APIDesk.key))
    }
    @Test("确认框写的就是要发的，没有模型一行；自动认出的写明是自动") func summary() async throws {
        let desk = try await APIDesk()
        for from in ["en", nil] as [LanguageID?] { _ = try await desk.sending(from: from) }
        _ = try await desk.sending("Password")
        #expect(desk.asked.map(\.title) == Array(repeating: "发送给测试厂商？", count: 3) && desk.asked[0].content == .text(APIDesk.text) && !desk.asked[0].hasModel)
        #expect(desk.asked[0].rows == [ReviewRow("地址", "api.example.invalid"), ReviewRow("语言", "英语 → 简体中文"), ReviewRow("费用", "2 段")])
        #expect(desk.asked[1].rows[1].value == "英语（自动） → 简体中文" && desk.asked[2].rows[1].value == "自动检测 → 简体中文")
    }
    @Test("添加服务时的测试：同一个适配器，样句，不列语言") func sample() async throws {
        let desk = try await APIDesk()
        let shown = try #require(desk.reviewer.asked.first), request = try #require(desk.transport.requests.first)
        #expect(shown.title == "测试测试厂商？" && shown.content == .text("Hello, world.") && shown.confirm == "测试")
        #expect(shown.rows == [ReviewRow("地址", "api.example.invalid"), ReviewRow("费用", "1 段")])
        #expect(request.url?.absoluteString == "https://api.example.invalid/translate" && request.carries("Hello, world."))
        #expect(desk.providers.kinds.map(\.id) == ["fake", "stamp", "extra", "model"] && !ProviderKind.fake.hasModels)
    }
    @Test("密钥与套餐对不上：写明是哪一项，请求没有发出；存下也不能用") func mismatch() async throws {
        let desk = try await APIDesk(empty: true)
        var draft = ProviderDraft(.fake, for: .translate)
        draft.values = [.address: APIDesk.address]; draft.secret = Secret("wrong-plan")
        draft.test = await desk.providers.test(draft)
        guard case .failure(let error) = draft.test?.result else { Issue.record("测试不该通过"); return }
        #expect(error == .rejected("密钥与套餐对不上") && error.text(service: "测试厂商", purpose: .translate) == "密钥与套餐对不上")
        let id = try await desk.providers.save(draft), log = try desk.start(by: id)
        #expect(await log.reaches(.failed(.needsSetup)))
        #expect(desk.transport.requests.isEmpty && desk.routes.map(\.state) == [.issue("要先测试")])
    }
    @Test("测试收到业务错误也算没通过", arguments: [("balance", ExternalError.insufficientBalance), ("clock", .rejected("电脑时间不准")), ("closed", .forbidden), ("?", .badResponse)]) func sampleFails(_ reply: String, _ expected: ExternalError) async throws {
        let desk = try await APIDesk()
        desk.transport.script = .init(text: reply)
        let test = await desk.providers.test(try #require(desk.providers.draft(of: desk.id)))
        #expect(throws: expected) { try test.result.get() }
    }

    // MARK: 记住确认

    @Test("勾了「不再询问」之后路线写明不用确认；改名不影响，换密钥、恢复询问就没了") func skipsConfirm() async throws {
        let desk = try await APIDesk()
        #expect(desk.routes.map(\.skipsConfirm) == [false])
        try await remember(desk)
        #expect(desk.routes.map(\.skipsConfirm) == [true])
        try await desk.edit { $0.values[.name] = "改了名" }
        #expect(desk.routes.map(\.skipsConfirm) == [true])
        desk.providers.setReviewConsent(nil, of: desk.id)
        #expect(desk.routes.map(\.skipsConfirm) == [false])
        try await remember(desk)
        try await desk.edit { $0.secret = Secret("another") }
        #expect(desk.routes.map(\.skipsConfirm) == [false])
    }
    /// 勾着「不再询问」发过一次。之后再弹框就算取消。
    private func remember(_ desk: APIDesk) async throws {
        desk.reviewer.choice = .confirmAndRemember
        let log = try desk.start()
        #expect(await eventually { log.events.last == .waiting(.confirm) })
        log.run.proceed()
        #expect(await eventually { log.isOver })
        desk.reviewer.choice = .cancel
        desk.begin()
    }
    @Test("不许问又没记住：不弹框、不让开、不发，回到待发送；之后许问才弹") func withheld() async throws {
        let desk = try await APIDesk(), log = try desk.start()
        #expect(await log.reaches(.detected("en"), .waiting(.confirm)))
        log.run.proceed(mayAsk: false)
        #expect(await log.reaches(.detected("en"), .waiting(.confirm), .waiting(.confirm)))
        await desk.settle()
        #expect(desk.asked.isEmpty && desk.sent.isEmpty && desk.stage.asides == 0)
        log.run.proceed()
        #expect(await eventually { log.isOver })
        #expect(desk.asked.count == 1 && desk.sent.count == 1 && desk.stage.asides == 1 && desk.stage.returns == 1)
    }
    @Test("记住了：许不许问都不弹框、选区不让开，每次恰好发一次") func remembered() async throws {
        let desk = try await APIDesk()
        try await remember(desk)
        let asides = desk.stage.asides
        for (times, mayAsk) in [(1, false), (2, true)] {
            let log = try desk.start()
            #expect(await eventually { log.events.last == .waiting(.confirm) })
            log.run.proceed(mayAsk: mayAsk)
            #expect(await eventually { log.isOver })
            #expect(desk.sent.count == times && desk.asked.isEmpty && desk.stage.asides == asides)
        }
    }

    // MARK: 两家各用各的

    @Test("签名在正文里的厂商：账号、随机串、时间都由适配器补上，不进确认框；换一家重新确认，密钥不混用") func signed() async throws {
        let desk = try await APIDesk(), stamp = try await desk.add(.stamp, key: APIDesk.stampKey)
        desk.begin()
        for id in [stamp, desk.id, stamp] {
            let log = try await desk.sending("denied", from: "en", by: id)
            #expect(await eventually { log.events.last == Self.output(["denied"]) })
        }
        #expect(desk.sent.count == 3 && desk.asked.map(\.title) == ["发送给签名厂商？", "发送给测试厂商？", "发送给签名厂商？"])
        #expect(desk.sent.map { $0.url?.absoluteString } == ["https://stamp.example.invalid/api", "https://api.example.invalid/translate", "https://stamp.example.invalid/api"])
        #expect(desk.sent.map { $0.value(forHTTPHeaderField: "X-Key") } == [nil, APIDesk.key, nil] && !desk.sent[1].carries(APIDesk.stampKey))
        func form(_ request: URLRequest) -> [String: String] {
            var parts = URLComponents(); parts.percentEncodedQuery = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            return Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        }
        let first = form(desk.sent[0]), last = form(desk.sent[2])
        #expect(first["q"] == "denied" && first["app"] == "demo-app" && first["sign"] == "6-demo-app-stamp-secret-true" && first.count == 4)
        #expect(first["salt"]?.isEmpty == false && first["salt"] != last["salt"])   // 每次确认后都是新的
        #expect(!"\(desk.asked)".contains(APIDesk.stampKey) && !"\(desk.asked)".contains("salt"))
    }

    // MARK: 网址参数、区域、没有密钥

    @Test("没有密钥也能测试、能翻译；区域填了才带；网址参数照样发出，加号不走样") func keyless() async throws {
        let desk = try await APIDesk(), plain = try await desk.addExtra(), regional = try await desk.addExtra(region: " eastasia ")
        #expect(desk.routes.map(\.state) == [.ready, .ready, .ready])
        for id in [plain, regional] {
            let log = try await desk.sending("denied", from: "en", by: id)
            #expect(await eventually { log.events.last == .finished(TranslationOutput(text: "译", segments: ["译"], from: "en")) })
        }
        #expect(desk.sent.map { $0.url?.absoluteString } == Array(repeating: "https://extra.example.invalid/translate?api-version=1&note=a%2Bb", count: 2))
        #expect(desk.sent.map { $0.value(forHTTPHeaderField: "X-Key") } == [nil, nil] && desk.sent.map { $0.value(forHTTPHeaderField: "X-Region") } == [nil, "eastasia"])
    }
    @Test("要密钥的没有密钥时照旧报密钥无效；不要的收到空串") func secrets() throws {
        let service = ServiceConfiguration(id: "x", name: "x", kind: "x", purpose: .translate, endpoint: try ServiceEndpoint(APIDesk.address), region: "eastasia")
        let request = TranslationRequest(segments: ["a"], from: "en", to: "zh-Hans", route: TranslationRoute(engine: "translate.api"))
        func headers(_ vendor: any TranslationVendor, _ secret: Secret?) throws(ExternalError) -> [String: String] {
            let adapter = VendorAdapter(vendor: vendor, request: request)
            return try adapter.authentication(for: try adapter.draft((), for: service), service: service, secret: secret, at: .distantPast).headers
        }
        #expect(throws: ExternalError.unauthorized) { try headers(FakeVendor(), nil) }
        #expect(try headers(ExtraVendor(), nil) == ["X-Region": "eastasia"])
        #expect(try headers(ExtraVendor(), Secret("k")) == ["X-Region": "eastasia", "X-Key": "k"])
    }
    @Test("网址参数算在确认的内容里：换了参数，旧确认失效，什么都不发") func query() async throws {
        let desk = try await APIDesk(), id = try await desk.addExtra(), client = desk.center.client(for: desk.bench.ledger.host)
        func call(_ version: String) -> ExternalCall<VendorAdapter> {
            ExternalCall(VendorAdapter(vendor: ExtraVendor(version: version), request: TranslationRequest(segments: ["a"], from: "en", to: "zh-Hans", route: desk.route(of: id))), input: (), service: id)
        }
        for (version, sent) in [("2", 0), ("1", 1)] {
            guard case .approved(let approval) = try await client.confirm(call("1")) else { Issue.record("没有确认"); return }
            if sent == 0 { await #expect(throws: ExternalError.stale) { try await client.send(call(version), approval: approval) } } else { _ = try await client.send(call(version), approval: approval) }
            #expect(desk.sent.count == sent)
        }
    }
    @Test("出处跟着路线，没有的是空") func credit() async throws {
        let desk = try await APIDesk()
        _ = try await desk.addExtra()
        #expect(desk.routes.map(\.credit) == [nil, ExtraVendor.credit])
    }

    // MARK: 预检与语言

    @Test("超限、不支持的语言在本机拦下：不弹确认框，不发，不截断") func precheck() async throws {
        let desk = try await APIDesk()
        let long = try desk.start("a\nb\nc\nd"), target = try desk.start(to: "fr"), source = try desk.start(from: "ko")
        #expect(await long.reaches(.failed(.tooLong(count: 4, limit: 3, unit: .segments))))
        #expect(await target.reaches(.failed(.unsupported("fr"))))
        #expect(await source.reaches(.failed(.unsupported("ko"))))
        #expect(desk.asked.isEmpty && desk.sent.isEmpty)
        let model = desk.open("a\nb\nc\nd")
        #expect(await eventually { model.notice == PanelNotice(lead: .failure, text: "4 / 3 段", buttons: [.pickPart]) })
        model.selection = "a\nb"
        model.translate()
        #expect(await eventually { model.shown == "译a\n译b" })
        #expect(desk.sent.count == 1 && !desk.sent[0].carries("c"))
    }
    @Test("原文已经是目标语言就不发，自己指明源语言时照译；认不出也不拦") func languages() async throws {
        let desk = try await APIDesk(), same = try desk.start("登录失败：密码不正确"), forced = try desk.start("登录失败：密码不正确", from: "zh-Hans")
        #expect(await same.reaches(.detected("zh-Hans"), .failed(.sameLanguage("zh-Hans"))))
        #expect(await forced.reaches(.failed(.sameLanguage("zh-Hans"))))
        let other = try desk.start("登录失败：密码不正确", from: "ja")
        #expect(await other.reaches(.waiting(.confirm)))
        #expect(desk.sent.isEmpty && desk.asked.isEmpty)
        let unknown = try await desk.sending("Password")
        #expect(await unknown.reaches(.waiting(.confirm), .working(.sending), Self.output(["Password"], from: nil)))
        let engine = try desk.kit.directory.engine(for: desk.route), lists = await engine.languages(for: desk.route)
        #expect(Set(lists.from.map(\.id)) == ["en", "ja", "zh-Hans", "zh-Hant"] && Set(lists.to.map(\.id)) == ["en", "zh-Hans"] && desk.sent.count == 1)
    }
    @Test("混排的原文不算已经是目标语言：照常待发送，不谎报源语言，原样发出", arguments: [
        ("今天天气很好\nThe quick brown fox jumps over the lazy dog and runs away from the hunters", "en"), ("这个报错是什么意思？\nLogin failed: incorrect password for user admin", "en"),
        ("Login failed，請重試", "en"), ("Login failed: incorrect password\nOK", "en"),
        ("登录失败：密码不正确，请重新输入，或者联系管理员\nLogin failed", "zh-Hans"), ("今天天气很好，我们一起去公园散步\n開啟", "zh-Hans"),
    ] as [(String, LanguageID)]) func mixed(_ text: String, _ target: LanguageID) async throws {
        let desk = try await APIDesk(), log = try desk.start(text, to: target)
        #expect(await log.reaches(.waiting(.confirm)))
        log.run.proceed()
        #expect(await log.reaches(.waiting(.confirm), .working(.sending), Self.output(Segments.split(text), from: nil)))
        #expect(desk.asked.map { $0.rows[1].value } == ["自动检测 → \(Languages.name(target))"] && desk.sent.count == 1)
    }
    @Test("每行都是目标语言才拦：数字行、句中夹的英文词不影响", arguments: [
        ("Login failed: incorrect password\nPermission denied (publickey)\n404", "en"), ("登录失败：密码不正确\n这个 API 的 key 无效，请重试", "zh-Hans"),
        ("你好\n完成", "zh-Hans"), ("登录失败：密码不正确\n完成", "zh-Hans"),   // 简繁同形的两种都算
    ] as [(String, LanguageID)]) func allSame(_ text: String, _ target: LanguageID) async throws {
        let desk = try await APIDesk(), log = try desk.start(text, to: target)
        #expect(await log.reaches(.detected(target), .failed(.sameLanguage(target))))
        #expect(desk.sent.isEmpty && desk.asked.isEmpty)
    }
    @Test("厂商分不出简繁时，用本机认出的") func script() async throws {
        let desk = try await APIDesk(), log = try desk.start("登入失敗：密碼不正確，請重新輸入", to: "en")
        #expect(await log.reaches(.detected("zh-Hant"), .waiting(.confirm)))
        log.run.proceed()
        #expect(await eventually { log.events.last == Self.output(["登入失敗：密碼不正確，請重新輸入"], from: "zh-Hant") })
    }

    // MARK: 发不了与没发成

    @Test("没测过、密钥已知无效、只用系统自带：不弹确认框，也不发") func unusable() async throws {
        let desk = try await APIDesk(), new = try await desk.add(isTested: false)
        #expect(desk.routes.map(\.title) == ["测试厂商", "测试厂商 2"] && desk.routes.map(\.state) == [.ready, .issue("要先测试")])
        let untested = try desk.start(by: new)
        #expect(await untested.reaches(.failed(.needsSetup)))
        desk.transport.script = .init(status: 403)
        _ = await desk.providers.test(try #require(desk.providers.draft(of: desk.id)))
        desk.begin()
        #expect(desk.routes.first?.state == .issue("密钥无效"))
        let bad = try desk.start()
        #expect(await bad.reaches(.failed(.badKey)))
        desk.providers.setSystemOnly(true)
        #expect(desk.routes.map(\.state) == [.systemOnly, .systemOnly])
        let limited = try desk.start()
        #expect(await limited.reaches(.failed(.systemOnly)))
        #expect(desk.asked.isEmpty && desk.sent.isEmpty)
    }
    @Test("各种失败各有各的说法，都只发过一次、不跟随、不重发、不换别家", arguments: [
        (.init(status: 302), .redirected), (.init(status: 402), .quota(.balance)), (.init(status: 403), .badKey), (.init(status: 418), .forbidden), (.init(status: 429), .rateLimited), (.init(status: 456), .quota(.monthly)),
        (.init(status: 413), .tooLong(count: 4, limit: 3, unit: .segments)), (.init(status: 503), .server(503)),
        (.init(text: "balance"), .quota(.balance)), (.init(text: "clock"), .clockSkew), (.init(text: "closed"), .forbidden), (.init(text: "<html>"), .badReply),
        (.init(error: URLError(.notConnectedToInternet), failsBeforeReply: true), .offline), (.init(error: URLError(.cannotConnectToHost), failsBeforeReply: true), .unreachable),
        (.init(error: URLError(.timedOut), failsBeforeReply: true), .timeout(billed: true)), (.init([Data("o".utf8)], error: URLError(.networkConnectionLost)), .timeout(billed: true)),
        (.init([Data("o".utf8)], error: URLError(.notConnectedToInternet)), .timeout(billed: true)), (.init(error: URLError(.cancelled), failsBeforeReply: true), .timeout(billed: true)),
    ] as [(FakeTransport.Script, TranslationFailure)]) func failures(_ script: FakeTransport.Script, _ expected: TranslationFailure) async throws {
        let desk = try await APIDesk()
        desk.transport.script = script
        let log = try await desk.sending()
        #expect(await log.reaches(.detected("en"), .waiting(.confirm), .working(.sending), .failed(expected)))
        await desk.settle()
        #expect(desk.sent.count == 1 && desk.asked.count == 1 && desk.kit.remote.runs.isEmpty)
    }
    @Test("厂商说得清的，非 2xx 也整路到面板，不变成「出错（400）」", arguments: [
        (400, "language", "附加厂商不支持日语", .changeService), (200, "language", "附加厂商不支持日语", .changeService), (400, "long", "5,312 / 5,000 字符", .pickPart),
        (403, "off", "没开启这个接口", .setUp), (200, "off", "没开启这个接口", .setUp), (400, "blocked", "内容被拦下了", .changeService), (500, "unknown", "认不出语言", .pickSource),
        (400, "400074", "附加厂商出错（400074）", .retry(asks: true)), (503, "503000", "附加厂商出错（503000）", .retry(asks: true)), (400, "<html>", "附加厂商出错（400）", .retry(asks: true)),
        (402, "402", "附加厂商余额不足", .changeService), (402, "402001", "附加厂商出错（402001）", .retry(asks: true)),
    ] as [(Int, String, String, PanelNotice.Button)]) func spoken(_ status: Int, _ body: String, _ text: String, _ button: PanelNotice.Button) async throws {
        let desk = try await APIDesk(), id = try await desk.addExtra(), model = desk.open("denied", by: id)
        #expect(await eventually { model.phase == .waiting(.confirm) })
        desk.transport.script = .init(status: status, text: body)
        model.press(.send)
        #expect(await eventually { model.notice?.text == text })
        #expect(model.notice?.buttons == [button] && desk.sent.count == 1 && desk.asked.count == 1)
    }
    @Test("记下的只配它自己那次回复：取消、限制、过期、断网照公共错误走；钥匙串与电脑时间的原因原样给出") func heard() {
        let adapter = VendorAdapter(vendor: ExtraVendor(), request: TranslationRequest(segments: ["a"], from: "en", to: "zh-Hans", route: TranslationRoute(engine: "translate.api")))
        let error = adapter.failure(status: 400, body: Data("language".utf8))
        #expect(error == .server(400) && adapter.failure(for: error) == .unsupported("ja"))
        for (error, expected) in [(.cancelled, .cancelled), (.systemOnly, .systemOnly), (.stale, .engineClosed), (.offline, .offline), (.noReply(mayCharge: true), .timeout(billed: true)), (.noSecret, .refused("钥匙串没有给出密钥", .setUp))] as [(ExternalError, TranslationFailure)] {
            #expect(adapter.failure(for: error) == expected)
        }
    }
    @Test("测试时遇到：说清的原因原样给表单；六位业务码撤掉「已验证」，对方一时故障留着", arguments: [
        (403, "off", .rejected("没开启这个接口"), false), (200, "off", .rejected("没开启这个接口"), false), (400, "400074", .server(400074), false), (503, "503000", .server(503), true), (500, "off", .server(500), true),
    ] as [(Int, String, ExternalError, Bool)]) func verdict(_ status: Int, _ body: String, _ expected: ExternalError, _ stays: Bool) async throws {
        let desk = try await APIDesk(), id = try await desk.addExtra()
        desk.transport.script = .init(status: status, text: body)
        let test = await desk.providers.test(try #require(desk.providers.draft(of: id)))
        #expect(throws: expected) { try test.result.get() }
        #expect(desk.routes.last?.state == (stays ? .ready : .issue("要先测试")))
    }
    @Test("超时按收不收费分两句；重试要重新确认，没确认就没有第二次请求；原文还在", arguments: [(true, "没收到结果，可能已计费"), (false, "没收到完整结果，服务可能已处理过")])
    func timeout(_ metered: Bool, _ text: String) async throws {
        let desk = try await APIDesk(metered: metered), model = desk.open()
        #expect(await eventually { model.phase == .waiting(.confirm) })
        desk.transport.script = .init(error: URLError(.timedOut), failsBeforeReply: true)
        model.press(.send)
        #expect(await eventually { model.notice == PanelNotice(lead: .failure, text: text, buttons: [.retry(asks: true)]) })
        await desk.settle()
        #expect(desk.sent.count == 1 && desk.asked.count == 1 && model.text == APIDesk.text)
        desk.reviewer.choice = .cancel
        model.press(.retry(asks: true))
        #expect(await eventually { desk.asked.count == 2 && model.phase == .waiting(.confirm) })
        #expect(desk.sent.count == 1)
    }
    @Test("系统问要不要给密钥时点了取消：什么都没发，回到待发送，再发要重新确认") func refusedKey() async throws {
        let desk = try await APIDesk(), log = try desk.start(from: "en")
        #expect(await log.reaches(.waiting(.confirm)))
        desk.keychain.isRefused = true
        log.run.proceed()
        #expect(await log.reaches(.waiting(.confirm), .working(.sending), .waiting(.confirm)))
        await desk.settle()
        #expect(desk.sent.isEmpty && desk.asked.count == 1)
        desk.keychain.isRefused = false
        log.run.proceed()
        #expect(await eventually { log.events.last == Self.output(APIDesk.parts) })
        #expect(desk.sent.count == 1 && desk.asked.count == 2)
    }

    // MARK: 限制、改动与关闭

    enum Step: CaseIterable { case waiting, reviewing, sending }
    /// 走到这一步停住。
    private func pause(_ desk: APIDesk, at step: Step, _ gate: Gate) async throws -> PanelModel {
        let model = desk.open()
        #expect(await eventually { model.phase == .waiting(.confirm) })
        switch step {
        case .waiting: break
        case .reviewing:
            desk.reviewer.open = gate
            model.press(.send)
            #expect(await eventually { gate.arrivals == 1 })
        case .sending:
            desk.transport.script = .init(staysOpen: true)
            model.press(.send)
            #expect(await eventually { desk.sent.count == 1 && model.phase == .running(.sending, partial: nil) })
        }
        return model
    }
    @Test("途中打开「只用系统自带」：旧确认作废，迟到的结果不写回，关掉后不重放", arguments: Step.allCases) func systemOnly(_ step: Step) async throws {
        let desk = try await APIDesk(), gate = Gate(), model = try await pause(desk, at: step, gate)
        desk.providers.setSystemOnly(true)
        #expect(await eventually { model.phase == .blocked(.systemOnly) })
        gate.open()
        desk.transport.push("ok"); desk.transport.end()
        await desk.settle()
        #expect(model.phase == .blocked(.systemOnly) && model.shown == nil)
        desk.providers.setSystemOnly(false)
        await desk.settle()
        #expect(model.phase == .idle && desk.sent.count == (step == .sending ? 1 : 0))
    }
    @Test("看着确认框时换了密钥：旧确认作废，一个请求都没有；要重新测试才能再发，旧密钥不留") func rekeyed() async throws {
        let desk = try await APIDesk(), gate = Gate(), log = try desk.start(from: "en")
        #expect(await log.reaches(.waiting(.confirm)))
        desk.reviewer.open = gate
        log.run.proceed()
        #expect(await eventually { gate.arrivals == 1 })
        try await desk.edit { $0.secret = Secret("new-secret") }
        #expect(await log.reaches(.waiting(.confirm), .waiting(.confirm)))
        gate.open()
        desk.reviewer.open = nil
        log.run.proceed()
        #expect(await eventually { log.events.last == .failed(.needsSetup) })
        #expect(desk.sent.isEmpty && desk.asked.count == 1)
        #expect(await eventually { Array(desk.secrets.items.values) == ["new-secret"] })
    }
    @Test("在途时删掉服务：当场结束，迟到的不写回") func removed() async throws {
        let desk = try await APIDesk()
        desk.transport.script = .init(staysOpen: true)
        let log = try await desk.sending()
        try await desk.providers.remove(desk.id)
        #expect(await eventually { log.events.last == .failed(.engineClosed) })
        desk.transport.push("ok"); desk.transport.end()
        await desk.settle()
        #expect(log.events.last == .failed(.engineClosed) && desk.sent.count == 1 && desk.routes.isEmpty && desk.secrets.items.isEmpty)
    }
    @Test("关掉翻译接口：等着的、在途的都当场结束，别的引擎照常，账上归零，不重发") func disabled() async throws {
        let desk = try await APIDesk(), waiting = try desk.start()
        #expect(await eventually { waiting.events.last == .waiting(.confirm) })
        desk.transport.script = .init(staysOpen: true)
        let busy = try await desk.sending(), theirs = TranslateBench.deepL.id
        let other = RunLog(try desk.kit.directory.engine(for: theirs).start(TranslationRequest(segments: ["a"], from: nil, to: "zh-Hans", route: theirs), on: desk.stage))
        try await desk.bench.runtime.disable(["translate.api"])
        #expect(await eventually { waiting.events.last == .failed(.engineClosed) && busy.events.last == .failed(.engineClosed) })
        #expect(desk.bench.ledger.entries(of: "translate.api").isEmpty && desk.bench.instance(TranslateAPIComponent.self) == nil)
        #expect(desk.kit.directory.routes.map(\.title) == ["DeepL", "有道"])
        desk.transport.push("ok"); desk.transport.end()
        await desk.settle()
        #expect(desk.sent.count == 1 && busy.events.last == .failed(.engineClosed))
        desk.kit.remote.last?.finish()
        #expect(await eventually { other.isOver })
        #expect(desk.kit.remote.last?.cancels == 0)
    }
    @Test("停用要等到请求真的了结，可以重复；不靠目录也守得住") func shutdown() async throws {
        let desk = try await APIDesk(), component = try #require(desk.bench.runtime.activate("translate.api").0 as? TranslateAPIComponent)
        desk.transport.script = .init(staysOpen: true)
        let log = RunLog(component.engine.start(TranslationRequest(segments: ["denied"], from: "en", to: "zh-Hans", route: desk.route), on: desk.stage))
        #expect(await log.reaches(.waiting(.confirm)))
        log.run.proceed()
        #expect(await eventually { desk.sent.count == 1 })
        try await component.shutdown()
        #expect(desk.bench.ledger.entries().isEmpty)
        try await component.shutdown()
        #expect(await log.reaches(.waiting(.confirm), .working(.sending), .failed(.engineClosed)))
    }

    // MARK: 路线

    @Test("路线只有用于翻译、又装着适配器的服务；模型接口不算") func routes() async throws {
        let desk = try await APIDesk()
        _ = try await desk.add(.model, isTested: false)
        #expect(desk.routes == [RouteInfo(id: desk.route, title: "测试厂商", symbol: "server.rack", isExternal: true)])
        #expect(desk.providers.entries(for: []).isEmpty)
    }
    @Test("默认关着；开着但不翻译时不联网、不读钥匙串、账上为零") func idle() async throws {
        #expect(!TranslateAPIComponent.manifest.enabledByDefault)
        let desk = try await APIDesk(), reads = desk.secrets.reads
        #expect(desk.routes.count == 1)
        await desk.settle()
        #expect(desk.sent.isEmpty && desk.asked.isEmpty && desk.secrets.reads == reads && desk.bench.ledger.entries().isEmpty)
    }
    @Test("源码里没有自己的网络、日志、剪贴板，也不打开链接") func sources() throws {
        let folder = (0..<3).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }.appending(path: "Sources/Plugins/Translate/API")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        #expect(!files.isEmpty)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in ["URLSession", "URLRequest", "Logger", "os_log", "print(", "NSPasteboard", "NSWorkspace"] { #expect(!text.contains(word), "\(file.lastPathComponent)：\(word)") }
        }
    }
}
