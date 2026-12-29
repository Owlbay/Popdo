import AppKit
import Contracts
import ExternalRequests
@testable import Popdo
import Providers
import SwiftUI
import Testing

/// 不显示任何窗口：只看模型、提示窗的文字与登记。
@MainActor @Suite(.timeLimit(.minutes(1))) final class 服务页 {
    private let folder = temporaryFolder()
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func app(_ secrets: any SecretStore, _ registrations: [Registration] = Composition.registrations) -> Composition {
        Composition(shell: RecordingShell(), defaults: UserDefaults(suiteName: folder.appending(path: "defaults").path)!, dataFolder: folder, permissions: NoPermissions(), focus: FakeDesk().focus, secrets: secrets, registrations: registrations)
    }

    @Test func 有可添加的服务才有这一页_排在快捷键之后() throws {
        // 只登记这一页：别的组件会带来自己的服务类型。
        let bench = ProviderBench(), app = app(bench.secrets, [.hostServices]), settings = app.makeSettings(autosaveName: "")
        #expect(!settings.model.entries.contains { $0.id == "services" })
        app.providers.add(.chatTranslation)
        let ids = settings.model.entries.map(\.id)
        #expect(settings.window == nil && ids.firstIndex(of: "services") == ids.firstIndex(of: "hotkeys")! + 1)
        #expect(settings.model.entries.first { $0.id == "services" }?.title == "服务")
    }
    @Test func 打开页面与存下服务_一个请求都不发() async throws {
        let bench = ProviderBench(), app = app(bench.secrets)
        try await bench.add(.model, .ocr, [.name: "视觉模型", .address: "https://vision.example.invalid/v1", .model: "m"])
        let page = NSHostingView(rootView: ServicesPage(bench.model, center: app.pluginCenter))
        page.frame = CGRect(x: 0, y: 0, width: 636, height: 560); page.layoutSubtreeIfNeeded()
        #expect(bench.model.purposes == [.ocr, .translate, .transcribe] && bench.model.entries.count == 1)
        bench.model.edit(bench.model.entries[0].id)
        #expect(bench.model.sheet?.form?.title == "视觉模型" && bench.sent == 0 && bench.reviewer.asked.isEmpty)
        withExtendedLifetime(page) {}
    }
    @Test func 定位过来时标出那个用途_取走就清掉() async throws {
        let bench = ProviderBench(), app = app(bench.secrets)
        app.pluginCenter.landing = SettingsLanding(page: "services", anchor: "translate")
        let page = NSHostingView(rootView: ServicesPage(bench.model, center: app.pluginCenter))
        page.frame = CGRect(x: 0, y: 0, width: 636, height: 560); page.layoutSubtreeIfNeeded()
        #expect(await eventually { app.pluginCenter.landing == nil })
        #expect(bench.model.revealed == .translate)
        app.pluginCenter.landing = SettingsLanding(page: "permissions")
        page.layoutSubtreeIfNeeded(); for _ in 0..<50 { await Task.yield() }
        #expect(app.pluginCenter.landing != nil && bench.model.revealed == .translate)   // 别页的不动
        app.pluginCenter.landing = SettingsLanding(page: "services")
        #expect(await eventually { app.pluginCenter.landing == nil && bench.model.revealed == nil })   // 没指明哪个用途，就不再标着上次的
    }

    // MARK: 从别处直接来添加

    /// 带着去处打开页面。宿主视图不进窗口，表单只在模型里，不会真的弹出来。
    private func page(_ model: ProviderSettingsModel, _ app: Composition, _ landing: SettingsLanding? = nil) -> NSView {
        app.pluginCenter.landing = landing
        let page = NSHostingView(rootView: ServicesPage(model, center: app.pluginCenter))
        page.frame = CGRect(x: 0, y: 0, width: 636, height: 560); page.layoutSubtreeIfNeeded()
        return page
    }
    /// 页面已经开着时再给一个去处，等它取走。不在窗口里的视图不会自己刷新，要再排一遍版。
    private func arrives(_ page: NSView, _ app: Composition, _ landing: SettingsLanding) async -> Bool {
        app.pluginCenter.landing = landing
        return await eventually { page.layoutSubtreeIfNeeded(); return app.pluginCenter.landing == nil }
    }
    private func place(_ purpose: String, _ kinds: [String]) -> SettingsLanding { SettingsLanding(page: "services", anchor: purpose, adding: kinds) }

    @Test func 直接来添加_能选的不止一种_只列这些_停在第一种() async throws {
        let bench = ProviderBench(), app = app(bench.secrets), page = page(bench.model, app, place("translate", ["youdao", "deepl", "没有这种"]))   // 页面刚出现
        #expect(await eventually { app.pluginCenter.landing == nil && bench.model.sheet != nil })
        let sheet = try #require(bench.model.sheet)
        #expect(sheet.kinds.map(\.id) == ["deepl", "youdao"] && sheet.kind == "deepl" && sheet.form == nil && bench.model.revealed == .translate)
        bench.model.proceed()
        #expect(sheet.form?.title == "DeepL" && sheet.form?.purpose == .translate)
        bench.model.close()
        #expect(bench.model.revealed == .translate)   // 表单收起后标记还在，接着就能选首选
        // 页面已经开着，再来一次；没指明类型就是这个用途的全部。
        #expect(await arrives(page, app, place("translate", [])))
        #expect(bench.model.sheet?.kinds.map(\.id) == ["deepl", "youdao", "model"])
        bench.model.sheet?.kind = "model"; bench.model.proceed()
        #expect(bench.model.sheet?.form?.purpose == .translate && bench.sent == 0 && bench.reviewer.asked.isEmpty && bench.asked.isEmpty)
        withExtendedLifetime(page) {}
    }
    @Test func 直接来添加_只有一种_直接是它的表单_用于预选带来的用途() async throws {
        let bench = ProviderBench(), app = app(bench.secrets), page = page(bench.model, app, place("translate", ["model"]))
        #expect(await eventually { bench.model.sheet?.form != nil })
        let form = try #require(bench.model.sheet?.form)
        #expect(form.title == "模型接口" && form.purpose == .translate && form.kind.uses == [.ocr, .translate, .transcribe] && bench.model.revealed == .translate)
        form.purpose = .transcribe
        #expect(form.purpose == .transcribe)   // 仍可以改
        bench.model.close()
        #expect(await arrives(page, app, place("ocr", ["paddleocr"])))   // 页面已经开着
        #expect(bench.model.sheet?.form?.title == "PaddleOCR" && bench.model.revealed == .ocr && bench.sent == 0)
        withExtendedLifetime(page) {}
    }
    @Test func 直接来添加_一种也没有_只标出用途() async throws {
        let bench = ProviderBench(), app = app(bench.secrets), page = page(bench.model, app)
        for kinds in [["没有这种"], ["whisper.cpp"]] {   // 不认得的编号；认得，但不能用于翻译
            bench.model.reveal(nil)
            #expect(await arrives(page, app, place("translate", kinds)))
            #expect(bench.model.sheet == nil && bench.model.revealed == .translate, "\(kinds)")
        }
        withExtendedLifetime(page) {}
    }
    @Test func 直接来添加_已经有表单或列表开着_原样不动() async throws {
        let bench = ProviderBench(), app = app(bench.secrets), page = page(bench.model, app), form = bench.form()
        for kinds in [["model"], ["deepl", "youdao"]] {
            #expect(await arrives(page, app, place("translate", kinds)))
            #expect(bench.model.sheet?.form === form && form.purpose == .ocr)
            #expect([.name, .address, .secret, .model].map(form.text) == ["视觉模型", "https://vision.example.invalid/v1", ProviderBench.key, "demo-vision-7b"])
        }
        bench.model.close(); bench.model.add()
        let sheet = try #require(bench.model.sheet)
        sheet.kind = "whisper.cpp"
        #expect(await arrives(page, app, place("translate", ["model"])))
        #expect(bench.model.sheet === sheet && sheet.kind == "whisper.cpp" && sheet.form == nil)
        withExtendedLifetime(page) {}
    }
    @Test func 直接来添加_用途不认得_只打开这一页() async throws {
        let bench = ProviderBench(), app = app(bench.secrets), page = page(bench.model, app, place("没有这个", ["deepl", "model"]))
        #expect(await eventually { app.pluginCenter.landing == nil })
        #expect(bench.model.sheet == nil && bench.model.revealed == nil)
        withExtendedLifetime(page) {}
    }
    /// 用正式登记的类型。
    @Test func 从翻译接口来正好是六家_页上自己的添加照旧全列() throws {
        let bench = ProviderBench(), app = app(bench.secrets), model = ProviderSettingsModel(directory: app.providers, ask: { _, _ in .cancel }, window: { nil })
        model.start(); defer { model.stop() }
        model.add(for: "translate", only: ["deepl", "youdao", "google", "azure", "niutrans", "libretranslate"])
        #expect(model.sheet?.kinds.map(\.title) == ["DeepL", "有道", "谷歌翻译", "微软翻译", "小牛翻译", "LibreTranslate"] && model.sheet?.kind == "deepl")
        model.close()
        model.add()
        #expect(model.sheet?.kinds.map(\.title) == ["DeepL", "有道", "谷歌翻译", "微软翻译", "小牛翻译", "LibreTranslate", "模型接口", "PaddleOCR", "whisper.cpp"] && model.sheet?.kind == "deepl")
        model.sheet?.kind = "model"; model.proceed()
        #expect(model.sheet?.form?.purpose == .ocr)   // 没有带来用途，仍取第一种
    }

    // MARK: 只用系统自带

    @Test func 没有进行中的请求就不问_拨关也不重发() async throws {
        let bench = ProviderBench(), id = try await bench.add(.deepL, .translate, tested: true)
        try bench.providers.setPreferred(id, for: .translate)
        let sent = bench.sent
        bench.model.setSystemOnly(true)
        #expect(bench.model.isSystemOnly && bench.asked.isEmpty)
        let row = try #require(bench.model.preferences.first { $0.id == .translate })
        #expect(row.selected == nil && row.trouble == nil && row.choices.first?.title == "系统翻译")
        #expect(row.choices.filter { $0.id != nil }.allSatisfy { $0.state == .blocked("已设为只用系统自带") })
        bench.model.setSystemOnly(false)
        #expect(bench.model.preferences.first { $0.id == .translate }?.selected == id && bench.sent == sent)
    }
    /// 第二下赶在页面更新之前也要算数。
    @Test func 开关连点两下_回到原样() async throws {
        let bench = ProviderBench(), app = app(bench.secrets)
        let page = NSHostingView(rootView: ServicesPage(bench.model, center: app.pluginCenter))
        page.frame = CGRect(x: 0, y: 0, width: 636, height: 560); page.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> HeaderSwitch.Switch? { view as? HeaderSwitch.Switch ?? view.subviews.lazy.compactMap(find).first }
        let button = try #require(find(page))
        button.performClick(nil); #expect(bench.model.isSystemOnly)
        button.performClick(nil); #expect(!bench.model.isSystemOnly)
    }
    @Test func 有进行中的请求先问_取消就不变_确定后当场停下() async throws {
        let bench = ProviderBench(), form = bench.form(.deepL, [.secret: ProviderBench.key])
        bench.wire.reply.isHeld = true
        form.test()
        #expect(await eventually { bench.providers.inFlight == 1 })
        bench.answer = { _ in 1 }
        bench.model.setSystemOnly(true)
        try #require(await eventually { bench.asked.count == 1 })
        #expect(bench.asked[0].title == "只用系统自带？" && bench.asked[0].text == "停止正在进行的 1 个外接请求。发出的内容无法撤回。" && bench.asked[0].buttons == ["只用系统自带", "取消"])
        #expect(!bench.model.isSystemOnly && form.isTesting)
        bench.answer = { _ in 0 }
        #expect(await eventually { bench.model.setSystemOnly(true); return bench.model.isSystemOnly })
        #expect(await eventually { !form.isTesting })
        bench.wire.release("好")
        #expect(!form.isVerified && form.testFailure == nil && !form.canTest && bench.sent == 1)
        bench.model.setSystemOnly(false)
        #expect(!form.isVerified && !form.isTesting && bench.sent == 1)   // 关掉以后不重放
    }

    // MARK: 首选

    @Test func 没测过的先测试_通过了才设成首选() async throws {
        let bench = ProviderBench(), id = try await bench.add(.deepL, .translate)
        bench.reviewer.choice = .cancel
        bench.model.choose(id, for: .translate)
        #expect(bench.model.testing == .translate)
        #expect(await eventually { bench.model.testing == nil && bench.reviewer.asked.count == 1 })
        #expect(bench.providers.preferred(for: .translate) == nil && bench.sent == 0 && bench.asked.isEmpty)   // 自己取消的不必再说
        bench.reviewer.choice = .confirm
        bench.model.choose(id, for: .translate)
        #expect(await eventually { bench.providers.preferred(for: .translate) == id })
        #expect(bench.reviewer.asked.last?.isTest == true && bench.sent == 1)
        bench.model.choose(nil, for: .translate)
        #expect(bench.providers.preferred(for: .translate) == nil)
    }
    @Test func 密钥无效_首选不变_改密钥打开它的表单() async throws {
        let bench = ProviderBench(), id = try await bench.add(.youdao, .translate, [.account: "demo-app"])
        bench.wire.reply.status = 401
        bench.model.choose(id, for: .translate)
        #expect(await eventually { bench.model.sheet != nil })
        #expect(bench.asked.map(\.title) == ["「有道」没有通过测试"] && bench.asked[0].text == "密钥无效" && bench.asked[0].buttons == ["改密钥…", "关闭"])
        let form = try #require(bench.model.sheet?.form)
        #expect(bench.providers.preferred(for: .translate) == nil && form.focus == .secret && form.failure(in: .secret) == "有道不接受这个密钥" && form.wasRefused)
        // 之后它在菜单里灰显，写明原因。
        #expect(bench.model.preferences.first { $0.id == .translate }?.choices.last?.state == .blocked("密钥无效"))
    }
    @Test func 密钥无效时正在填别的表单_只说原因_填的都在() async throws {
        let bench = ProviderBench(), id = try await bench.add(.youdao, .translate, [.account: "demo-app"])
        bench.wire.reply.status = 401
        bench.model.choose(id, for: .translate)
        let form = bench.form()   // 测试还没有结果
        #expect(bench.model.testing == .translate)
        try #require(await eventually { bench.asked.count == 1 && bench.model.testing == nil })
        #expect(bench.asked[0].text == "有道不接受这个密钥" && bench.asked[0].buttons == ["关闭"])
        bench.model.edit(id)
        #expect(bench.model.sheet?.form === form && form.text(.secret) == ProviderBench.key && form.text(.model) == "demo-vision-7b")
    }
    @Test func 别的失败只说原因_不给改密钥() async throws {
        let bench = ProviderBench(), id = try await bench.add(.whisper, .transcribe, [.address: "http://127.0.0.1:8080"], key: nil)
        bench.wire.reply.error = URLError(.cannotConnectToHost)
        bench.model.choose(id, for: .transcribe)
        try #require(await eventually { bench.asked.count == 1 })
        #expect(bench.asked[0].title == "「whisper.cpp」没有通过测试" && bench.asked[0].text == "whisper.cpp 连不上" && bench.asked[0].buttons == ["关闭"])
        #expect(bench.model.sheet == nil && bench.providers.preferred(for: .transcribe) == nil)
    }
    @Test func 停止_换项_离开本页_都取消测试_迟到的不算() async throws {
        let bench = ProviderBench(), id = try await bench.add(.deepL, .translate)
        for (round, stop) in [{ bench.model.cancelTrial() }, { bench.model.choose(nil, for: .translate) }, { bench.model.stop() }].enumerated() {
            bench.model.start()
            bench.wire.reply.isHeld = true
            bench.model.choose(id, for: .translate)
            #expect(await eventually { bench.sent == round + 1 })
            stop()
            #expect(bench.model.testing == nil)
            #expect(await eventually { bench.providers.inFlight == 0 })
            bench.wire.release("好")
            for _ in 0..<50 { await Task.yield() }
            #expect(bench.providers.preferred(for: .translate) == nil && bench.asked.isEmpty && bench.entry(id).capability == .untested)
        }
    }
    @Test func 首选的服务不能用了_写明原因_不替用户换() async throws {
        let bench = ProviderBench(), id = try await bench.add(.deepL, .translate, tested: true)
        bench.model.choose(id, for: .translate)
        #expect(bench.model.preferences.first { $0.id == .translate }?.trouble == nil)
        try await bench.providers.remove(id)
        let row = try #require(bench.model.preferences.first { $0.id == .translate })
        #expect(row.selected == id && row.trouble == "已删除")
    }
    /// 原因写在旁边，按钮上的名称不发灰。
    @Test func 首选的密钥失效了_仍是可用的样子_再选它什么也不发生() async throws {
        let bench = ProviderBench(), app = app(bench.secrets), id = try await bench.add(.youdao, .translate, [.account: "demo-app"], tested: true), other = try await bench.add(.deepL, .translate)
        try bench.providers.setPreferred(id, for: .translate)
        bench.wire.reply.status = 401
        for id in [id, other] {
            var draft = try #require(bench.providers.draft(of: id)); draft.secret = Secret("\(ProviderBench.key)2")
            draft.test = await bench.providers.test(draft, on: nil); try await bench.providers.save(draft)
        }
        let page = Offstage(ServicesPage(bench.model, center: app.pluginCenter), width: 636, height: 700)
        func menus(_ view: NSView) -> [NSPopUpButton] { (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap(menus) }
        let menu = try #require(menus(page.view).first { $0.titleOfSelectedItem == "有道" }), sent = bench.sent
        #expect(menu.selectedItem?.isEnabled == true && menu.selectedItem?.badge?.stringValue == "密钥无效" && menu.itemArray.first { $0.title == "DeepL" }?.isEnabled == false)
        #expect(page.elements.first { $0.value as? String == "有道，密钥无效" }?.isEnabled == true && page.labeled("密钥无效") != nil)   // 旁白念得到原因，不念成停用
        menu.sendAction(menu.action, to: menu.target)
        for _ in 0..<50 { await Task.yield() }
        #expect(bench.sent == sent && bench.asked.isEmpty && bench.model.testing == nil && bench.model.sheet == nil && bench.providers.preferred(for: .translate) == id && menu.titleOfSelectedItem == "有道")
    }
    @Test func 记着不再询问的服务多一行_点了恢复询问就没了() async throws {
        let bench = ProviderBench(), app = app(bench.secrets), id = try await bench.add(.deepL, .translate, tested: true)
        func page() -> Offstage { Offstage(ServicesPage(bench.model, center: app.pluginCenter), width: 636, height: 700) }
        #expect(page().labeled("恢复询问") == nil)   // 只能在确认框里打开，这里没有打开它的东西
        try await bench.remember(id)
        let page = page()
        #expect(page.texts.contains("发送前不再询问"))
        try #require(page.labeled("恢复询问")).press()
        #expect(await eventually { !bench.entry(id).skipsReview })
        #expect(await eventually { page.labeled("恢复询问") == nil })
        _ = try await bench.center.client(for: bench.ledger.host).confirm(ExternalCall(ProviderBench.Sample(), input: (), service: id))
        #expect(bench.reviewer.asked.count == 3)   // 测试、勾选的那次、恢复以后
    }
    /// 正式装配里出口与服务配置之间隔着一层中转。
    @Test func 装配之后记得住也收得回() async throws {
        let bench = ProviderBench(), app = app(bench.secrets, [.hostServices])
        app.providers.add(ProviderBench.plain(.deepL, .translate))
        app.serviceDirectory = app.providers.source
        var draft = ProviderDraft(.deepL, for: .translate)
        draft.secret = Secret(ProviderBench.key)
        let id = try await app.providers.save(draft), center = ExternalCenter(directory: app.serviceRelay, transport: bench.wire, reviewer: bench.reviewer, log: { _ in })
        try await bench.remember(id, through: center)
        #expect(app.providers.entries.first?.skipsReview == true && app.serviceRelay.skipsReview(of: id))
        try await bench.remember(id, through: center)
        #expect(bench.reviewer.asked.count == 1)
        app.serviceRelay.setReviewConsent(nil, of: id)
        #expect(app.providers.entries.first?.skipsReview == false)
    }
    /// 名称长得放不下时收的是菜单，状态与「停止」要完整。英文界面用的就是这一条，中文里拿长名字代替。
    @Test func 首选一行放不下时_先收菜单() async throws {
        let bench = ProviderBench(), app = app(bench.secrets)
        /// 旁白树里按名字找的一处，与「翻译」那一行的菜单。
        func row() throws -> (find: (String) -> CGRect?, menu: CGRect) {
            let page = Offstage(ServicesPage(bench.model, center: app.pluginCenter), width: 426, height: 700), elements = page.elements
            func menus(_ view: NSView) -> [NSPopUpButton] { (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap(menus) }
            let menu = try #require(menus(page.view).first { $0.titleOfSelectedItem?.hasPrefix("很长") == true })
            return ({ label in withExtendedLifetime(page) { elements.first { $0.label == label }?.frame } }, menu.convert(menu.bounds, to: nil))
        }
        let long = try await bench.add(.youdao, .translate, [.name: String(repeating: "很长的名称", count: 8), .account: "demo-app"], tested: true)
        try bench.providers.setPreferred(long, for: .translate)
        let other = try await bench.add(.deepL, .translate)
        bench.wire.reply.isHeld = true
        bench.model.choose(other, for: .translate)
        do {
            let (find, menu) = try row(), stop = try #require(find("停止"))
            let natural = NSHostingView(rootView: Button("停止") {}.controlSize(.large)).fittingSize.width
            #expect(find("测试中") != nil && abs(stop.width - natural) < 1 && stop.maxX <= menu.minX && menu.width >= 100 && menu.maxX <= 426 - 38, "\(stop) \(natural) \(menu)")
        }
        bench.model.cancelTrial(); bench.model.start(); bench.wire.reply = .init(status: 401)
        var draft = try #require(bench.providers.draft(of: long)); draft.secret = Secret("\(ProviderBench.key)2")
        draft.test = await bench.providers.test(draft, on: nil); try await bench.providers.save(draft)
        let (find, menu) = try row(), trouble = try #require(find("密钥无效"))
        #expect(trouble.width >= textWidth("密钥无效", .systemFont(ofSize: 12, weight: .medium)) + 17 && trouble.maxX <= menu.minX && menu.width >= 88 && menu.maxX <= 426 - 38, "\(trouble) \(menu)")
    }
    /// 离屏画出来有没有字：放不下几个字时整段不画，旁白照念。中文不走这条。
    @Test func 网址只剩一丝时不画_旁白照念() throws {
        func page(_ width: CGFloat, _ canHide: Bool = true) -> Offstage { Offstage(HostText(host: "api.example.invalid", canHide: canHide).font(.system(size: 12)).lineLimit(1).frame(width: width, alignment: .leading), width: width, height: 20) }
        func isDrawn(_ page: Offstage) throws -> Bool {
            let image = try #require(page.view.bitmapImageRepForCachingDisplay(in: page.view.bounds)); page.view.cacheDisplay(in: page.view.bounds, to: image)
            return (0..<image.pixelsWide).contains { x in (0..<image.pixelsHigh).contains { (image.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.3 } }
        }
        #expect(try [12, 30, 60, 300].map { try isDrawn(page($0)) } == [false, false, true, true] && isDrawn(page(30, false)))
        #expect([12, 60, 300].allSatisfy { page($0).texts.contains { $0.contains("api.example.invalid") } })
    }
    /// 整行的悬停提示写着名称与地址，旁白已经念过，不再念一遍。
    @Test func 已添加的一行_旁白不重复念名称与地址() async throws {
        let bench = ProviderBench(), app = app(bench.secrets)
        try await bench.add(.deepL, .translate, tested: true)
        let page = Offstage(ServicesPage(bench.model, center: app.pluginCenter), width: 636, height: 700)
        #expect(page.texts.contains { $0.contains("DeepL") && $0.contains("api-free.deepl.com") && $0.contains("已验证") })
        let helps = page.elements.compactMap(\.help)
        #expect(!helps.contains { $0.contains("api-free.deepl.com") || $0 == "系统翻译" }, "\(helps)")
    }
}

/// 要屏幕：表单挂在真的设置窗上，按键走系统的分发。
@MainActor @Suite(.serialized, .ownsScreen) final class 服务页上屏 {
    private let folder = temporaryFolder(), desk = FakeDesk(), bench = ProviderBench()
    deinit { try? FileManager.default.removeItem(at: folder) }
    /// - Parameter landing: 开窗之前就放好的去处。
    private func present(at landing: SettingsLanding? = nil) throws -> (PopdoSettingsWindow, NSWindow, PluginCenterModel) {
        let app = Composition(shell: RecordingShell(), defaults: UserDefaults.fresh, dataFolder: folder, permissions: NoPermissions(), focus: desk.focus, secrets: bench.secrets), model = bench.model
        let settings = PopdoSettingsWindow(focus: desk.focus, autosaveName: "") {
            [SidebarEntry("services", "服务", symbol: "server.rack", section: .general) { ServicesPage(model, center: app.pluginCenter) }]
        }
        app.pluginCenter.landing = landing
        settings.present("services")
        return (settings, try #require(settings.window), app.pluginCenter)
    }

    @Test func 直接来添加_窗口刚打开与已经开着_表单都挂在设置窗上() async throws {
        let (settings, window, center) = try present(at: SettingsLanding(page: "services", anchor: "translate", adding: ["deepl", "youdao"])); defer { window.close() }
        try #require(await eventually { window.attachedSheet?.isKeyWindow == true })
        #expect(window.isVisible && bench.model.sheet?.kinds.map(\.id) == ["deepl", "youdao"])
        press(53, "\u{1b}", in: window.attachedSheet!)
        try #require(await eventually { window.attachedSheet == nil && self.bench.model.sheet == nil })
        center.landing = SettingsLanding(page: "services", anchor: "translate", adding: ["model"])
        try #require(await eventually { window.attachedSheet?.isKeyWindow == true })
        #expect(bench.model.sheet?.form?.purpose == .translate && bench.sent == 0)
        bench.model.close()
        #expect(await eventually { window.attachedSheet == nil })
        withExtendedLifetime(settings) {}
    }

    @Test func 选类型用上下键与回车_Esc收起() async throws {
        let (settings, window, _) = try present(); defer { window.close() }
        #expect(await eventually { window.isKeyWindow })
        bench.model.add()
        try #require(await eventually { window.attachedSheet?.isKeyWindow == true })
        let sheet = window.attachedSheet!
        #expect(await eventually { press(125, "\u{F701}", in: sheet); return self.bench.model.sheet?.kind != "deepl" })   // 键盘停到列表上要等一轮
        for _ in 0..<5 { press(126, "\u{F700}", in: sheet) }
        #expect(await eventually { self.bench.model.sheet?.kind == "deepl" })
        press(36, "\r", in: sheet)
        #expect(await eventually { self.bench.model.sheet?.form?.title == "DeepL" } && window.attachedSheet === sheet)   // 同一张，不另开
        press(53, "\u{1b}", in: sheet)
        #expect(await eventually { window.attachedSheet == nil && self.bench.model.sheet == nil } && window.isVisible)
        withExtendedLifetime(settings) {}
    }
    @Test func 测试中按Esc只停测试_表单留着() async throws {
        let (settings, window, _) = try present(); defer { window.close() }
        let form = bench.form(.deepL, [.secret: ProviderBench.key])
        try #require(await eventually { window.attachedSheet?.isKeyWindow == true })
        let sheet = window.attachedSheet!
        #expect(await eventually { form.window() === sheet })   // 确认框贴在表单上
        bench.wire.reply.isHeld = true
        form.test()
        try #require(await eventually { self.bench.sent == 1 })
        for _ in 0..<50 { await Task.yield() }
        press(53, "\u{1b}", in: sheet)
        #expect(await eventually { !form.isTesting } && bench.model.sheet?.form === form && window.attachedSheet === sheet)
        bench.model.close()
        #expect(await eventually { window.attachedSheet == nil })
        withExtendedLifetime(settings) {}
    }
}
