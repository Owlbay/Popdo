import Contracts
import Testing
import ToolkitTestSupport
import TranslateCommon
@testable import TranslateSystem
import TranslateTestSupport

@MainActor @Suite struct 系统翻译 {
    private let desk: SystemDesk
    init() throws { desk = try SystemDesk() }

    @Test("语言包都在时直接译好，逐段对应，不碰外接引擎，也不允许下载") func installed() async throws {
        let log = try desk.start()
        #expect(await log.reaches(.detected("en"), .working(.receiving), SystemDesk.output("译one", "译two", from: "en")))
        #expect(await eventually { log.isOver })
        #expect(desk.translator.calls == [.init(segments: ["one", "two"], from: "en", to: "zh-Hans", allowsDownload: false)])
        #expect(desk.kit.remote.runs.isEmpty && desk.stage.asides == 0)
        #expect(await eventually { desk.kit.bench.ledger.entries().isEmpty })
    }
    @Test("自己选了源语言就不再判断，写法统一成不带地区的") func explicit() async throws {
        let log = try desk.start(["a"], from: "en-GB", to: "zh-CN")
        #expect(await log.reaches(.working(.receiving), SystemDesk.output("译a", from: "en")))
        #expect(desk.translator.detections == 0)
    }

    // MARK: 语言包

    @Test("缺语言包时停下，没点下载就什么也不做") func waits() async throws {
        desk.translator.set { $0.detected = "ja" }
        let log = try desk.start()
        #expect(await log.reaches(.detected("ja"), .waiting(.pack("ja"))))
        #expect(!log.isOver && desk.translator.calls.isEmpty && desk.stage.asides == 0)
        log.run.cancel()
    }
    @Test("取消下载回到缺语言包，不结束也不换引擎；再点一次下载，译的还是原来那几段", arguments: [TranslationFailure.cancelled, .server(nil)])
    func declined(_ failure: TranslationFailure) async throws {
        desk.translator.set { $0.detected = "ja"; $0.download = .fails(failure) }
        let log = try desk.start()
        #expect(await log.reaches(.detected("ja"), .waiting(.pack("ja"))))
        log.run.proceed()
        #expect(await log.reaches(.detected("ja"), .waiting(.pack("ja")), .working(.downloading("ja")), .waiting(.pack("ja"))))
        #expect(!log.isOver && desk.kit.remote.runs.isEmpty)
        #expect(desk.stage.asides == 1 && desk.stage.returns == 1)
        desk.translator.set { $0.download = .succeeds }
        log.run.proceed()
        #expect(await eventually { log.events.last == SystemDesk.output("译one", "译two", from: "ja") })
        #expect(desk.translator.calls.map(\.segments) == [["one", "two"], ["one", "two"]])
        #expect(desk.translator.calls.allSatisfy(\.allowsDownload) && desk.kit.remote.runs.isEmpty)
    }
    @Test("关掉下载框而语言包已在后台装好，就直接译，不再说缺") func behind() async throws {
        desk.translator.set { $0.detected = "ja"; $0.download = .finishesBehind }
        let log = try desk.start(["a"])
        #expect(await log.reaches(.detected("ja"), .waiting(.pack("ja"))))
        log.run.proceed()
        #expect(await log.reaches(.detected("ja"), .waiting(.pack("ja")), .working(.downloading("ja")), .working(.receiving), SystemDesk.output("译a", from: "ja")))
    }
    @Test("译的时候语言包没了，回到缺语言包") func lost() async throws {
        desk.translator.set { $0.losesPacks = true }
        let log = try desk.start()
        #expect(await log.reaches(.detected("en"), .working(.receiving), .waiting(.pack("en"))))
        log.run.cancel()
    }
    @Test("说缺的是真缺的那一门：系统首选语言不算，两门都不是时看源语言装了没有", arguments: [
        (["en", "zh-Hans"], "ja", "zh-Hans", "ja"), (["en", "zh-Hans"], "zh-Hans", "ja", "ja"),
        (["en", "zh-Hans"], "en", "ja", "ja"), (["en", "zh-Hans"], "ja", "en", "ja"), ([], "ja", "ko", "ja"),
        (["en", "zh-Hans", "zh-Hant"], "zh-Hant", "ja", "ja"), (["en", "zh-Hans"], "zh-Hant", "ja", "zh-Hant"),
    ] as [(Set<LanguageID>, LanguageID, LanguageID, LanguageID)])
    func missing(_ packs: Set<LanguageID>, _ from: LanguageID, _ to: LanguageID, _ expected: LanguageID) async throws {
        desk.translator.set { $0.installed = packs }
        let log = try desk.start(from: from, to: to)
        #expect(await log.reaches(.waiting(.pack(expected))))
        log.run.cancel()
    }

    // MARK: 译不了

    @Test("认不出、语言相同、不支持，各有各的结果，都不去翻译", arguments: [
        (nil, nil, "zh-Hans", [.failed(.unknownLanguage)]),
        ("zh-Hans", nil, "zh-Hans", [.detected("zh-Hans"), .failed(.sameLanguage("zh-Hans"))]),
        (nil, "en-US", "en", [.failed(.sameLanguage("en"))]),
        ("bo", nil, "zh-Hans", [.detected("bo"), .failed(.unsupported("bo"))]),
        (nil, "en", "bo", [.failed(.unsupported("bo"))]),
        // 简体、繁体都支持，只是互相不能译：不能说系统翻译不支持首选的简体中文。
        (nil, "zh-Hans", "zh-Hant", [.failed(.unsupported("zh-Hant"))]),
    ] as [(LanguageID?, LanguageID?, LanguageID, [TranslationEvent])])
    func refused(_ detected: LanguageID?, _ from: LanguageID?, _ to: LanguageID, _ expected: [TranslationEvent]) async throws {
        desk.translator.set { $0.detected = detected }
        let log = try desk.start(from: from, to: to)
        #expect(await eventually { log.isOver })
        #expect(log.events == expected && desk.translator.calls.isEmpty)
    }
    @Test("真是另一种中文时照实说是哪一种，不说成已经是目标语言", arguments: [("開啟", "zh-Hant", "zh-Hans"), ("打开", "zh-Hans", "zh-Hant")] as [(String, LanguageID, LanguageID)])
    func otherScript(_ text: String, _ detected: LanguageID, _ to: LanguageID) async throws {
        desk.translator.set { $0.detected = detected }
        let log = try desk.start([text], to: to)
        #expect(await log.reaches(.detected(detected), .failed(.unsupported("zh-Hant"))))
    }
    @Test("「你好」「完成」简繁同形：不论猜成哪一种，译成中文都说原文已经是", arguments: ["你好", "完成"], [("zh-Hant", "zh-Hans"), ("zh-Hans", "zh-Hant"), ("zh-Hans", "zh-Hans")] as [(LanguageID, LanguageID)])
    func homograph(_ text: String, _ languages: (detected: LanguageID, to: LanguageID)) async throws {
        desk.translator.set { $0.detected = languages.detected }
        let log = try desk.start([text], to: languages.to)
        #expect(await log.reaches(.detected(languages.to), .failed(.sameLanguage(languages.to))))
        #expect(desk.translator.calls.isEmpty)
    }
    @Test("简繁同形的译成外语时按系统首选语言算，不去要另一种中文的语言包") func homographOut() async throws {
        desk.translator.set { $0.detected = "zh-Hant"; $0.installed = ["en", "zh-Hans"] }
        let log = try desk.start(["你好"], to: "en")
        #expect(await log.reaches(.detected("zh-Hans"), .working(.receiving), SystemDesk.output("译你好", from: "zh-Hans")))
    }
    @Test("系统没译出来就说出错；不是用户取消的，不当成取消", arguments: [(TranslationFailure.badReply, TranslationFailure.badReply), (.cancelled, .server(nil))])
    func failed(_ thrown: TranslationFailure, _ shown: TranslationFailure) async throws {
        desk.translator.set { $0.failure = thrown }
        let log = try desk.start()
        #expect(await log.reaches(.detected("en"), .working(.receiving), .failed(shown)))
        #expect(desk.translator.calls.count == 1)
    }

    // MARK: 取消与停用

    @Test("取消当场结束；系统没停下来，迟到的译文也出不来") func cancelled() async throws {
        let gate = Gate()
        desk.translator.set { $0.gate = gate; $0.ignoresCancel = true }
        let log = Log(desk.component.engine.start(TranslationRequest(segments: ["a"], from: nil, to: "zh-Hans", route: .system), on: desk.stage))   // 不经目录，看引擎自己守不守得住；下面停用那条同
        #expect(await eventually { gate.arrivals == 1 })
        log.run.cancel()
        #expect(await log.reaches(.detected("en"), .working(.receiving), .failed(.cancelled)))
        gate.open()
        #expect(await eventually { desk.kit.bench.ledger.entries().isEmpty })
        #expect(log.events.count == 3)
    }
    @Test("关掉系统翻译：在途的、等着下载的都当场结束，别的引擎照常，账上归零") func disabled() async throws {
        desk.translator.set { $0.gate = Gate() }
        let busy = try desk.start(from: "en"), waiting = try desk.start(from: "ja")
        #expect(await busy.reaches(.working(.receiving)))
        #expect(await waiting.reaches(.waiting(.pack("ja"))))
        let other = Log(try desk.kit.directory.engine(for: TranslateBench.deepL.id).start(TranslationRequest(segments: ["a"], from: nil, to: "zh-Hans", route: TranslateBench.deepL.id), on: desk.stage))
        try await desk.kit.bench.runtime.disable(["translate.system"])
        #expect(await busy.reaches(.working(.receiving), .failed(.engineClosed)))
        #expect(await waiting.reaches(.waiting(.pack("ja")), .failed(.engineClosed)))
        #expect(desk.kit.bench.ledger.entries(of: "translate.system").isEmpty && desk.kit.bench.instance(TranslateSystemComponent.self) == nil)
        #expect(desk.kit.directory.routes.map(\.title) == ["DeepL", "有道"])
        #expect(await other.reaches(.waiting(.confirm)))
        desk.kit.remote.last?.finish()
        #expect(await eventually { other.isOver })
        #expect(desk.kit.remote.last?.cancels == 0)
    }
    @Test("系统卡住时如实说没停干净，停下来后重试就好") func stuck() async throws {
        let gate = Gate()
        desk.translator.set { $0.gate = gate; $0.ignoresCancel = true }
        let log = try desk.start()
        #expect(await eventually { gate.arrivals == 1 })
        await #expect(throws: ActionError.self) { try await desk.kit.bench.runtime.disable(["translate.system"]) }
        #expect(await eventually { log.events.last == .failed(.engineClosed) })
        gate.open()
        try await desk.kit.bench.runtime.release("translate.system")
        #expect(desk.kit.bench.ledger.entries(of: "translate.system").isEmpty && log.events.last == .failed(.engineClosed))
    }

    @Test("停用要等到系统真的停下才算完，可以重复停用") func shutdown() async throws {
        let gate = Gate()
        desk.translator.set { $0.gate = gate; $0.ignoresCancel = true }
        let log = Log(desk.component.engine.start(TranslationRequest(segments: ["a"], from: nil, to: "zh-Hans", route: .system), on: desk.stage))
        #expect(await eventually { gate.arrivals == 1 })
        var finished = 0
        let stops = (0..<2).map { _ in Task { try await desk.component.shutdown(); finished += 1 } }
        for _ in 0..<50 { await Task.yield() }
        #expect(finished == 0)
        #expect(await log.reaches(.detected("en"), .working(.receiving), .failed(.engineClosed)))   // 界面不必跟着等
        gate.open()
        for stop in stops { try await stop.value }
        #expect(desk.kit.bench.ledger.entries().isEmpty)
    }

    // MARK: 语言清单

    @Test("语言清单：系统首选语言最前、不标，其余没装的标出要下载") func languages() async throws {
        let lists = await desk.component.engine.languages(for: .system)
        #expect(lists.from.first == LanguageOption(id: "zh-Hans"))
        #expect(Set(lists.from.filter(\.needsDownload).map(\.id)) == ["ja", "ko", "fr", "zh-Hant"])
        #expect(lists.from == lists.to && lists.from.count == 6)
        #expect(desk.translator.calls.isEmpty)
    }
    @Test("繁体中文装好了就不标，尽管它与简体配不上") func traditional() async throws {
        desk.translator.set { $0.installed.insert("zh-Hant") }
        #expect(Set(await desk.component.engine.languages(for: .system).from.filter(\.needsDownload).map(\.id)) == ["ja", "ko", "fr"])
    }
    @Test("首选语言是系统翻译不支持的，照样标得出哪些没装") func foreign() async throws {
        desk.component.system.home = { "sv" }
        #expect(Set(await desk.component.engine.languages(for: .system).from.filter(\.needsDownload).map(\.id)) == ["ja", "ko", "fr", "zh-Hant"])
    }
}
