import AppKit
import AppWords
import Contracts
import ExternalRequests
@testable import Popdo
import Providers
import SwiftUI
import Testing

/// 添加与编辑表单的规则，不显示窗口。
@MainActor @Suite(.timeLimit(.minutes(1))) struct 服务表单 {
    private let list = #"{"data":[{"id":"demo-vision-7b"},{"id":"demo-vision-mini","input_modalities":["image"]},{"id":"demo-text-3b","input_modalities":["text"]}]}"#

    // MARK: 填写

    @Test func 先选类型再填_字段照类型() {
        let bench = ProviderBench()
        bench.model.add()
        #expect(bench.model.sheet?.kind == "deepl" && bench.model.sheet?.form == nil && bench.model.kinds.map(\.title) == ["DeepL", "有道", "模型接口", "PaddleOCR", "whisper.cpp"])
        func fields(_ kind: ProviderKind) -> [String] { bench.form(kind, [:]).fields.map(\.title) }
        #expect(fields(.deepL) == ["套餐", "密钥"] && fields(.youdao) == ["应用 ID", "应用密钥"] && fields(.model) == ["名称", "地址", "密钥", "模型"])
        #expect(fields(.paddleOCR) == ["地址", "密钥"] && fields(.whisper) == ["地址"])
        let form = bench.form(.model, [:])
        #expect(form.title == "模型接口" && form.kind.uses == [.ocr, .translate, .transcribe] && form.purpose == .ocr)
        #expect(form.placeholder(form.fields[2]) == "可不填" && form.placeholder(form.fields[1]).isEmpty)
    }
    @Test func 没填全不能添加_也不催_写错了停下来才说() {
        let bench = ProviderBench(), form = bench.form(.paddleOCR, [:])
        form.settle(.address)
        #expect(!form.canSave && !form.canTest && form.failure(in: .address) == nil && form.failure == nil)
        form.set("http://ocr.example.invalid/ocr", for: .address)
        #expect(form.failure(in: .address) == nil && !form.canSave)
        form.settle(.address)
        #expect(form.failure(in: .address) == "不是本机地址，要用 https")
        form.set("http://127.0.0.1:8080/ocr", for: .address)
        #expect(form.failure(in: .address) == nil && form.canSave && form.canTest && bench.sent == 0)
    }
    @Test func 没测试也能添加_存成未测试() async {
        let bench = ProviderBench(), form = bench.form()
        form.save()
        #expect(await eventually { bench.model.sheet == nil })
        let entry = bench.model.entries.first
        #expect(entry?.service.name == "视觉模型" && entry?.service.purpose == .ocr && entry?.connection == .untested && entry?.capability == .untested && bench.sent == 0)
        #expect(Array(bench.secrets.items.values) == [ProviderBench.key])
    }
    @Test func 密钥存不进_表单留着_说明原因() async {
        let bench = ProviderBench(), form = bench.form()
        bench.secrets.canWrite = false
        form.save()
        #expect(await eventually { form.failure != nil })
        #expect(form.failure == "密钥没有存进钥匙串" && bench.model.sheet?.form === form && form.canSave && bench.model.entries.isEmpty)
        form.set("改名", for: .name)
        #expect(form.failure == nil)
    }
    @Test func 存得慢时换了一张表单_不把新的收掉() async {
        let bench = ProviderBench(), form = bench.form()
        form.save()
        bench.model.close(); bench.model.add()
        #expect(await eventually { bench.model.entries.count == 1 && !form.isSaving })
        #expect(bench.model.sheet != nil)
    }

    // MARK: 密钥

    @Test func 编辑时不回显密钥_留空不改_换地址要重填() async throws {
        let bench = ProviderBench(), id = try await bench.add(.deepL, .translate, tested: true)
        bench.model.edit(id)
        let form = try #require(bench.model.sheet?.form), field = try #require(form.fields.first { $0.id == .secret })
        #expect(form.text(.secret).isEmpty && form.placeholder(field) == "已保存" && form.isVerified && form.fields.map(\.title) == ["名称", "套餐", "密钥"])
        form.set("我的 DeepL", for: .name)
        #expect(form.isVerified)   // 改名不影响验证
        form.set("https://api.deepl.com", for: .address)
        #expect(!form.isVerified && form.placeholder(field).isEmpty && form.failure(in: .secret) == "要填密钥" && !form.canSave)
        form.set("https://api-free.deepl.com", for: .address)
        #expect(form.isVerified && form.canSave)
        let kept = bench.secrets.items
        form.save()
        #expect(await eventually { bench.model.sheet == nil })
        #expect(bench.entry(id).service.name == "我的 DeepL" && bench.entry(id).capability == .verified && bench.secrets.items == kept)
    }
    @Test func 密钥不进转储_日志_偏好_界面文字() async throws {
        let bench = ProviderBench(), form = bench.form()
        form.test()
        #expect(await eventually { !form.isTesting })
        var dumped = ""
        dump(form, to: &dumped); dump(bench.model, to: &dumped)
        let host = NSHostingView(rootView: ProviderFormSheet(form: form))
        host.frame.size = host.fittingSize; host.layoutSubtreeIfNeeded()
        func texts(_ view: NSView) -> [String] { ((view as? NSSecureTextField) == nil ? (view as? NSTextField).map { [$0.stringValue] } ?? [] : []) + view.subviews.flatMap(texts) }
        func secure(_ view: NSView) -> Int { (view is NSSecureTextField ? 1 : 0) + view.subviews.reduce(0) { $0 + secure($1) } }
        #expect(secure(host) == 1 && texts(host).contains("https://vision.example.invalid/v1") && !texts(host).contains { $0.contains("机密") })
        form.save()
        #expect(await eventually { bench.model.sheet == nil })
        #expect(!bench.logged.isEmpty)
        for text in [dumped, bench.logged, String(decoding: bench.preferences.data ?? Data(), as: UTF8.self)] { #expect(!text.contains("机密")) }
        #expect(bench.wire.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer \(ProviderBench.key)" })
    }

    // MARK: 测试

    @Test func 测试通过_改任一项当场不算_改回来又算() async {
        let bench = ProviderBench(), form = bench.form(.deepL, [.secret: ProviderBench.key])
        form.test()
        #expect(form.isTesting && !form.canSave)
        #expect(await eventually { form.isVerified && !form.isTesting })
        #expect(bench.reviewer.asked.count == 1 && bench.reviewer.asked[0].isTest)
        form.set("另一把", for: .secret)
        #expect(!form.isVerified)
        form.set(ProviderBench.key, for: .secret)
        #expect(form.isVerified)
    }
    @Test func 失败写在对应的格子下_改一下就不说了() async {
        let bench = ProviderBench(), form = bench.form(.youdao, [.account: "demo-app", .secret: ProviderBench.key])
        bench.wire.reply.status = 401
        form.test()
        #expect(await eventually { form.failure(in: .secret) != nil })
        #expect(form.failure(in: .secret) == "有道不接受这个密钥" && form.failure(in: .account) == nil && form.failure == nil && form.wasRefused && form.canSave && form.canTest)
        form.set("另一把", for: .secret)
        #expect(form.failure(in: .secret) == nil && !form.wasRefused)
        bench.wire.reply.status = 429
        form.test()
        #expect(await eventually { form.failure != nil })
        #expect(form.failure == "有道请求太频繁" && form.failure(in: .secret) == nil)   // 哪一格都不是
    }
    @Test func 模型不合用写在模型下() async {
        let bench = ProviderBench(), form = bench.form()
        bench.wire.reply.text = #"{"choices":[{"message":{"content":"看不见"},"finish_reason":"stop"}]}"#
        form.test()
        #expect(await eventually { form.failure(in: .model) != nil })
        #expect(form.failure(in: .model) == "认不出样图" && form.failure == nil && form.wasRefused && !form.isVerified)
    }
    @Test func 测试时改了内容_停止_收起表单_迟到的结果都不算() async throws {
        for act in [{ $1.set("另一把", for: .secret) }, { $1.stopTest() }, { form, _ in form.close() }] as [@MainActor (ProviderSettingsModel, ProviderFormModel) -> Void] {
            let bench = ProviderBench(), form = bench.form(.deepL, [.secret: ProviderBench.key])
            bench.wire.reply.isHeld = true
            form.test()
            #expect(await eventually { bench.sent == 1 })
            act(bench.model, form)
            #expect(!form.isTesting)
            #expect(await eventually { bench.providers.inFlight == 0 })
            bench.wire.release("好"); for _ in 0..<50 { await Task.yield() }
            #expect(!form.isVerified && form.testFailure == nil && form.draft.test == nil && bench.sent == 1)
        }
    }

    @Test func 停下马上再测_旧的收尾不动新的() async throws {
        let bench = ProviderBench(), form = bench.form(.deepL, [.secret: ProviderBench.key]), id = try await bench.add(.deepL, .translate)
        bench.wire.reply.isHeld = true
        form.test(); bench.model.choose(id, for: .translate)
        #expect(await eventually { bench.sent == 2 })
        form.stopTest(); form.test()
        bench.model.choose(id, for: .translate)
        #expect(await eventually { bench.sent == 4 && bench.providers.inFlight == 2 })
        for _ in 0..<50 { await Task.yield() }
        #expect(form.isTesting && bench.model.testing == .translate)
        bench.wire.release("好")
        #expect(await eventually { form.isVerified && !form.isTesting && bench.providers.preferred(for: .translate) == id })
    }

    // MARK: 模型列表

    @Test func 取列表_不弹确认_不兼容的不能选_手动填写() async throws {
        let bench = ProviderBench(), form = bench.form()
        bench.wire.reply.text = list
        #expect(!form.showsModelMenu && form.listStatus() == nil && form.canRefresh)
        form.refresh()
        #expect(form.isListing && !form.canRefresh)
        #expect(await eventually { form.showsModelMenu && !form.isListing })
        #expect(bench.reviewer.asked.isEmpty && bench.sent == 1 && form.models.map(\.state) == [.untested, .claimed, .incompatible(.noImages)])
        form.purpose = .translate
        #expect(form.models.allSatisfy { $0.state == .untested } && bench.sent == 1)
        form.fillByHand()
        #expect(!form.showsModelMenu)
        form.set("my-model", for: .model)
        #expect(!form.showsModelMenu)   // 打字时不换控件
        form.settle(.model)
        #expect(form.showsModelMenu && form.models.map(\.id) == ["my-model", "demo-vision-7b", "demo-vision-mini", "demo-text-3b"])
        form.set("https://other.example.invalid/v1", for: .address)
        #expect(!form.showsModelMenu && form.listStatus() == nil)   // 换了地址，列表不再是它的
    }
    @Test func 模型名首尾带空格_菜单照样选中它() async throws {
        let bench = ProviderBench(), form = bench.form()
        form.set(" my-model ", for: .model)
        bench.wire.reply.text = list
        form.refresh()   // 点刷新不会让输入框失去焦点
        try #require(await eventually { form.showsModelMenu })
        let host = NSHostingView(rootView: ProviderFormSheet(form: form))
        host.frame.size = host.fittingSize; host.layoutSubtreeIfNeeded()
        func menu(_ view: NSView) -> NSPopUpButton? { view as? NSPopUpButton ?? view.subviews.lazy.compactMap(menu).first }
        #expect(menu(host)?.titleOfSelectedItem == "my-model")
        form.fillByHand(); form.set("other ", for: .model); form.settle(.model)
        #expect(form.showsModelMenu && form.models.first?.id == "other" && form.pickedModel == "other")
    }
    @Test func 列表什么时候取的() async throws {
        let bench = ProviderBench(), form = bench.form(), calendar = Calendar.current
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 20)))
        func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))! }
        bench.wire.reply.text = list; bench.clock = at(2026, 12, 23, 18, 20)
        form.refresh()
        #expect(await eventually { form.listStatus(now: now)?.text == "列表更新于昨天 18:20" })
        #expect(form.listStatus(now: at(2026, 12, 23, 21, 0))?.text == "列表更新于 18:20")
        bench.wire.reply.error = URLError(.cannotConnectToHost)
        form.refresh()
        #expect(await eventually { form.listFailure != nil })
        #expect(form.listStatus(now: now)?.text == "没连上，列表是昨天 18:20 的" && form.listStatus(now: now)?.isFailure == true && form.showsModelMenu && form.models.count == 3)
        // 原因自带句号的（英文有三种），接上列表时间后不能连着两个。
        #expect(ProviderFormModel.stale("No result. You may have been charged.", "18:20") == "No result. You may have been charged，列表是18:20 的")
        #expect(ProviderFormModel.time(at(2026, 11, 3, 9, 5), now: now) == "11月3日 9:05" && ProviderFormModel.time(at(2025, 1, 2, 9, 5), now: now) == "2025年1月2日 9:05")
    }
    @Test func 取列表时换地址或收起_迟到的不写回() async throws {
        let bench = ProviderBench(), form = bench.form()
        bench.wire.reply.isHeld = true
        form.refresh()
        #expect(await eventually { bench.sent == 1 })
        form.set("https://other.example.invalid/v1", for: .address)
        #expect(!form.isListing)
        form.refresh()
        #expect(await eventually { bench.sent == 2 })
        bench.model.close()
        #expect(await eventually { bench.providers.inFlight == 0 })
        bench.wire.release(list); for _ in 0..<50 { await Task.yield() }
        #expect(form.draft.models == nil && form.listFailure == nil)
    }

    // MARK: 只用系统自带与删除

    @Test func 只用系统自带时_仍能改名和删除_测试与刷新都不能() async throws {
        let bench = ProviderBench(), id = try await bench.add(.model, .ocr, [.name: "视觉模型", .address: "https://vision.example.invalid/v1", .model: "m"])
        bench.providers.setSystemOnly(true)
        bench.model.edit(id)
        let form = try #require(bench.model.sheet?.form)
        #expect(form.isLocked && form.fields.map(\.title) == ["名称", "模型"] && !form.canTest && !form.canRefresh && form.listStatus()?.text == "已设为只用系统自带")
        form.test(); form.refresh()
        #expect(!form.isTesting && !form.isListing && bench.sent == 0 && bench.reviewer.asked.isEmpty)
        form.set("看图", for: .name); form.save()
        #expect(await eventually { bench.model.sheet == nil })
        #expect(bench.entry(id).service.name == "看图")
        // 新添加也行，存下不联网。
        let added = bench.form(.deepL, [.secret: "k"])
        #expect(!added.isLocked && added.canSave && !added.canTest)
        added.save()
        #expect(await eventually { bench.model.entries.count == 2 && bench.model.sheet == nil } && bench.sent == 0)
    }
    @Test func 删除先问_取消什么都不变_删了密钥一起清() async throws {
        let bench = ProviderBench(), id = try await bench.add(.model, .ocr, [.name: "视觉模型", .address: "https://vision.example.invalid/v1", .model: "m"])
        bench.model.edit(id)
        let form = try #require(bench.model.sheet?.form)
        bench.answer = { $0.buttons.firstIndex { $0.title == "取消" }! }
        form.remove()
        try #require(await eventually { bench.asked.count == 1 && !form.isSaving })
        #expect(bench.asked[0].title == "删除「视觉模型」？" && bench.asked[0].text == "密钥和测试结果一起删除。" && Set(bench.asked[0].buttons) == ["取消", "删除"])
        #expect(bench.model.sheet != nil && bench.model.entries.count == 1 && bench.secrets.items.count == 1)
        bench.answer = { alert in
            let index = alert.buttons.firstIndex { $0.title == "删除" }!
            #expect(alert.buttons[index].keyEquivalent != "\r" && alert.buttons[index].hasDestructiveAction)
            return index
        }
        form.remove()
        #expect(await eventually { bench.model.sheet == nil && bench.model.entries.isEmpty })
        #expect(bench.secrets.items.isEmpty && bench.asked.count == 2)
    }
    @Test func 密钥没删掉_服务照样没了_另外说一声() async throws {
        let bench = ProviderBench(), id = try await bench.add(.deepL, .translate)
        bench.model.edit(id)
        bench.secrets.canDelete = false
        bench.answer = { $0.buttons.firstIndex { $0.title == "删除" } ?? 0 }
        bench.model.sheet?.form?.remove()
        try #require(await eventually { bench.asked.count == 2 })
        #expect(bench.model.sheet == nil && bench.model.entries.isEmpty && bench.asked[1].text == "服务已删除，密钥还在钥匙串里，下次再删")
    }
    @Test func 这个版本不支持的类型_看得到也删得掉() async throws {
        let old = ProviderBench(), id = try await old.add(.deepL, .translate), bench = ProviderBench([.chatVision], reopening: old)
        #expect(bench.model.entries.map(\.service.name) == ["DeepL"] && bench.secrets.items.count == 1)
        bench.model.edit(id)
        let form = try #require(bench.model.sheet?.form)
        #expect(form.fields.map(\.title) == ["名称"] && !form.canSave && !form.canTest && form.failure == "这个版本不支持")
        bench.answer = { $0.buttons.firstIndex { $0.title == "删除" }! }
        form.remove()
        #expect(await eventually { bench.model.sheet == nil && bench.model.entries.isEmpty })
        #expect(bench.secrets.items.isEmpty && bench.asked.map(\.title) == ["删除「DeepL」？"])
    }

    // MARK: 说明与入口

    /// 免费额度的四家。
    private static let free: [ProviderKind] = [.google, .azure, .niutrans, .libreTranslate]
    /// 旁白看得到的名字与角色，从外到里。
    private func elements(_ view: NSView) -> [(node: NSObject, name: String, role: String)] {
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))   // 没有旁白在用时 SwiftUI 不建这棵树
        view.frame.size = view.fittingSize; view.layoutSubtreeIfNeeded()
        func read(_ node: NSObject, _ name: String, _ old: NSAccessibility.Attribute) -> Any? {
            if node.responds(to: Selector(name)) { return node.perform(Selector(name))?.takeUnretainedValue() }
            let legacy = NSSelectorFromString("accessibilityAttributeValue:")
            return node.responds(to: legacy) ? node.perform(legacy, with: old.rawValue)?.takeUnretainedValue() : nil
        }
        func walk(_ node: NSObject, _ depth: Int) -> [(NSObject, String, String)] {
            if depth > 40 { return [] }
            let name = [read(node, "accessibilityLabel", .description), read(node, "accessibilityTitle", .title), read(node, "accessibilityValue", .value)].lazy.compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
            return [(node, name, read(node, "accessibilityRole", .role) as? String ?? "")] + (read(node, "accessibilityChildren", .children) as? [NSObject] ?? []).flatMap { walk($0, depth + 1) }
        }
        return walk(view, 0)
    }
    private func press(_ name: String, in view: NSView) throws {
        let action = Selector(("accessibilityPerformPress")), found = elements(view)
        let node = try #require(found.last { $0.name == name && $0.role == "AXButton" && $0.node.responds(to: action) }?.node, "\(found.map { "\($0.role) \($0.name)" })")
        _ = unsafeBitCast(node.method(for: action), to: (@convention(c) (NSObject, Selector) -> Bool).self)(node, action)
    }
    @Test func 说明与去申请都在_点了才打开网页() throws {
        let kinds = [.deepL, .youdao] + Self.free, bench = ProviderBench(kinds.map { ProviderBench.plain($0, .translate) })
        bench.model.add()
        #expect(bench.model.kinds.map(\.title) == ["DeepL", "有道", "谷歌翻译", "微软翻译", "小牛翻译", "LibreTranslate"])
        for kind in kinds {
            var opened: [URL] = []
            let host = NSHostingView(rootView: ProviderFormSheet(form: bench.form(kind, [:])).environment(\.openURL, OpenURLAction { opened.append($0); return .handled }))
            let names = elements(host).map(\.name)
            #expect(kind.note.map(names.contains) ?? (kind == .youdao), "\(kind.title)：\(names)")
            #expect(names.contains("去申请") && names.contains("查看密钥") == (kind.keys != nil) && names.contains("免责声明") == (kind.legal != nil), "\(kind.title)：\(names)")
            // 次序：去申请、查看密钥、免责声明。
            #expect(names.filter(["去申请", "查看密钥", "免责声明"].contains) == ["去申请"] + (kind.keys != nil ? ["查看密钥"] : []) + (kind.legal != nil ? ["免责声明"] : []), "\(kind.title)")
            #expect(opened.isEmpty)
            try press("去申请", in: host)
            if kind.keys != nil { try press("查看密钥", in: host) }
            #expect(try opened == [#require(kind.signUp)] + [kind.keys].compactMap(\.self))
        }
        #expect(bench.sent == 0 && bench.reviewer.asked.isEmpty)
    }
    /// 要设 TEST_RUNNER_POPDO_LANGUAGE=en 才跑。
    @Test(.enabled(if: Words.language == .en)) func 英文里LibreTranslate的链接写安装说明_有道的密钥叫AppSecret() async throws {
        let bench = ProviderBench(ProviderBench.all + [ProviderBench.plain(.libreTranslate, .translate)])
        func names(_ form: ProviderFormModel) -> [String] { elements(NSHostingView(rootView: ProviderFormSheet(form: form))).map(\.name) }
        #expect(names(bench.form(.libreTranslate, [:])).contains("Installation Guide") && names(bench.form(.deepL, [:])).contains("Get Started"))
        let youdao = try await bench.add(.youdao, .translate, [.account: "demo-app"])
        bench.model.close(); bench.wire.reply.status = 401
        bench.model.choose(youdao, for: .translate)
        #expect(await eventually { !bench.asked.isEmpty })
        #expect(bench.asked.first?.text == "Invalid app secret" && bench.asked.first?.buttons.first == "Change App Secret…")
        #expect(await eventually { bench.model.sheet?.form?.failure(in: .secret) == "Youdao didn’t accept this app secret" })
        // 服务页那一行也这么叫，而且写得下。
        let mark = ProviderStatus(connection: .invalidKey, capability: .untested, hasAppSecret: true), host = NSHostingView(rootView: mark)
        #expect(elements(host).map(\.name).contains("Invalid app secret") && host.fittingSize.width <= mark.width)
    }
    /// 要设 TEST_RUNNER_POPDO_LANGUAGE=en 才跑。正在填别的表单时，提示窗只说原因，那一句也要叫 app secret。
    @Test(.enabled(if: Words.language == .en)) func 英文里正在填别的表单_有道的原因也叫AppSecret() async throws {
        let bench = ProviderBench(), id = try await bench.add(.youdao, .translate, [.account: "demo-app"])
        bench.wire.reply.status = 401
        bench.model.choose(id, for: .translate)
        _ = bench.form()   // 测试还没有结果
        #expect(await eventually { !bench.asked.isEmpty })
        #expect(bench.asked.first?.text == "Youdao didn’t accept this app secret" && bench.asked.first?.buttons == ["Close"])
    }
    @Test func 免责声明默认收起_展开是全文_再点收起() async throws {
        let bench = ProviderBench([ProviderBench.plain(.google, .translate)]), legal = try #require(ProviderKind.google.legal)
        let host = NSHostingView(rootView: ProviderFormSheet(form: bench.form(.google, [:])))
        func isShown() -> Bool { elements(host).contains { $0.name == legal } }
        #expect(!isShown())
        let height = host.fittingSize.height
        try press("免责声明", in: host)
        #expect(await eventually { isShown() } && host.fittingSize.height > height + 100)
        try press("免责声明", in: host)
        #expect(await eventually { !isShown() } && host.fittingSize.height == height)
    }
    @Test func 没有说明的类型_表单与原来一样() {
        let bench = ProviderBench(ProviderBench.all + [ProviderBench.plain(.azure, .translate)])
        for kind in [ProviderKind.model, .paddleOCR, .whisper] {
            let host = NSHostingView(rootView: ProviderFormSheet(form: bench.form(kind, [:])))
            #expect(!elements(host).map(\.name).contains { $0 == "去申请" || $0 == "查看密钥" || $0 == "免责声明" }, "\(kind.title)")
        }
        // 同是两格，微软多一行说明（两行字 36、行距 12）；PaddleOCR 没有，也不留空位。有道只多链接那一格（格高 28、行距 12）。
        func size(_ kind: ProviderKind) -> CGSize { NSHostingView(rootView: ProviderFormSheet(form: bench.form(kind, [:]))).fittingSize }
        let plain = size(.paddleOCR), noted = size(.azure), linked = size(.youdao)
        #expect(plain.width == 350 && plain.height == noted.height - 48, "\(plain) \(noted)")
        #expect(linked.width == 350 && linked.height == plain.height + 40, "\(plain) \(linked)")
    }

    // MARK: 排版

    @Test func 有说明的表单宽440_链接跟在说明后面_放不下才整组换行() {
        let bench = ProviderBench(Self.free.map { ProviderBench.plain($0, .translate) })
        func size(_ kind: ProviderKind) -> CGSize { NSHostingView(rootView: ProviderFormSheet(form: bench.form(kind, [:]))).fittingSize }
        let sizes = Self.free.map(size)
        #expect(sizes.map(\.width) == [440, 440, 440, 440])
        // 说明加链接：谷歌三行，其余两行；谷歌比小牛少一格、多一行。
        #expect(sizes[1].height == sizes[2].height && sizes[2].height == sizes[3].height && sizes[0].height == sizes[1].height - 40 + 18, "\(sizes)")
    }
    @Test func 表单宽度与格高照画板() {
        let bench = ProviderBench()
        func size(_ view: some View) -> CGSize { let host = NSHostingView(rootView: view); host.layoutSubtreeIfNeeded(); return host.fittingSize }
        #expect(size(ProviderFormSheet(form: bench.form())).width == 440 && size(ProviderFormSheet(form: bench.form(.whisper, [:]))).width == 350)
        bench.model.add()
        #expect(size(KindPickerSheet(model: bench.model, sheet: bench.model.sheet!)).width == 350)
        // 服务页的状态列，中文都不超过画板的 76；认不出的旧原因再长也不撑宽。
        let states: [CapabilityState] = [.verified, .claimed, .untested, .incompatible(.noImages), .incompatible(.sampleUnread), .incompatible(.noModel), .incompatible(.other(String(repeating: "长", count: 20)))]
        let marks = states.map { ProviderStatus(connection: .ok, capability: $0) } + [.init(connection: .invalidKey, capability: .untested), .init(connection: .needsRetest, capability: .verified)]
        #expect(marks.allSatisfy { $0.width <= 76 })
        // 列宽是估出来的，估小了，最宽的那个自己就截断。
        for mark in marks where mark.capability != states.last { #expect(mark.width >= size(mark).width, "\(mark.connection) \(mark.capability)") }
    }
}
