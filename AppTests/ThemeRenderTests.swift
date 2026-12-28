import AppKit
import CommandRouting
import Contracts
import Hotkeys
@_spi(Appearance) import Look
@testable import Popdo
import SwiftUI
import Testing

/// 不碰系统的热键表。
@MainActor private final class NoKeys: HotkeyRegistrar {
    var reserved: Set<KeyCombo> { [] }
    func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {}
    func unregister(_ combo: KeyCombo) {}
}

/// 存着数据、留着内容，好让占用空间与正在运行都有行。
@MainActor private final class Shelf: Component {
    nonisolated static let manifest = ComponentManifest(id: "theme.shelf", title: "架子", enabledByDefault: true, actions: [ActionDescriptor(id: "theme.show", title: "显示")], storedData: ["记录"])
    init(context: ComponentContext) throws(ActionError) {}
    var holdings: [Holding] { [Holding(title: "3 张贴图", symbol: "pin", count: 0, action: "theme.show", detail: "2 张隐藏")] }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

/// 带一个搜索来源，关掉它搜索面板的占位字就会变。
@MainActor private final class Lens: Component, SearchProviding {
    nonisolated static let manifest = ComponentManifest(id: "theme.lens", title: "文件", enabledByDefault: true, actions: [], sources: [SearchSourceDescriptor(id: "lens", title: "文件", order: 1)])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func search(_ source: String, _ request: SearchRequest, update: @escaping @MainActor (SearchBatch) -> Void) -> Task<Void, Never>? { nil }
    func shutdown() async throws(ActionError) {}
}

/// 每个界面先按默认主题建好、画过，再换到暖色，要与直接按暖色建的逐像素相同（规格 C11）。窗口都不上屏。
/// 用 `scripts/languages/shots.sh` 跑时只出图、列文字，见 `Gallery`。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canJudge, "拉长版要传还没搬的目录")) final class 各主题出图 {
    private let folder = temporaryFolder()
    deinit { try? FileManager.default.removeItem(at: folder) }

    // MARK: 换主题

    /// 当前样子全应用只有一份，别的套件同时在跑：改到还原之间不许挂起。电脑里真实的辅助功能开关不看。
    private func themed(_ theme: Theme, _ body: () throws -> Void) rethrows {
        let old = LookState.current
        apply(LookState(theme: theme, increasesContrast: false, reducesTransparency: false)); defer { apply(old) }
        try body()
    }
    private func apply(_ state: LookState) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { LookState.apply(state) }
    }
    /// 连标题栏与窗口的底色一起画。
    private func picture(_ window: NSWindow) -> CGImage {
        let view = window.contentView!.superview!
        view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: .now + 0.03)   // 列表要等一轮才摆出行。这里嵌着跑，轮不到别的套件
        view.layoutSubtreeIfNeeded()
        let size = view.bounds.size
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage!
    }
    /// 哪几处有一整块纯黑（16 点见方以上，给出其中一格的左上角）。各主题的底色与文字都不是纯黑，没画到的地方也算。
    private func blacks(_ image: CGImage) -> [CGPoint] {
        let data = image.dataProvider!.data! as Data, row = image.bytesPerRow, side = 16
        return data.withUnsafeBytes { bytes in
            func isBlack(_ x: Int, _ y: Int) -> Bool { let at = y * row + x * 4; return bytes[at] == 0 && bytes[at + 1] == 0 && bytes[at + 2] == 0 }
            var found: [CGPoint] = []
            for y in stride(from: 0, to: image.height - side, by: side) {
                for x in stride(from: 0, to: image.width - side, by: side) where isBlack(x, y) {
                    if (0..<side * side).allSatisfy({ isBlack(x + $0 % side, y + $0 / side) }) { found.append(CGPoint(x: x / 2, y: y / 2)) }
                }
            }
            return found
        }
    }
    /// - Parameter isFull: 其余各套主题也都换过去画一遍。
    func check(_ name: String, isFull: Bool = false, _ make: () -> NSWindow) async {
        if let shots = Gallery.current {
            guard shots.wants(name) else { return }
            _ = NSScroller.preferredScrollerStyle   // 接着鼠标时，刚启动的进程过一会儿才知道滚动条要占宽：先问一声，几次出图才排得一样
            await Task.yield()
            return themed(shots.theme) { let window = make(); window.appearance = NSAppearance(named: shots.look); shots.keep(name, window, picture(window)) }
        }
        func bytes(_ image: CGImage) -> Data { image.dataProvider!.data! as Data }
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            await Task.yield()   // 一张要画零点几秒，连着画会让同时在跑的套件等到超时
            func built() -> NSWindow { let window = make(); window.appearance = NSAppearance(named: look); return window }
            themed(Theme.all[0]) {
                let window = built(), before = picture(window), note = "\(name) \(look == .aqua ? "浅" : "深")"
                themed(Theme.all[1]) {
                    LookState.refresh(window)
                    let after = picture(window), fresh = picture(built())
                    #expect(bytes(after) == bytes(fresh), "\(note)没有跟上")
                    #expect(bytes(after) != bytes(before), "\(note)没有变")
                    #expect(blacks(before) == [] && blacks(after) == [], "\(note)有整块纯黑")
                }
                for theme in isFull ? Theme.all.dropFirst(2) : [] {
                    themed(theme) {
                        LookState.refresh(window)
                        let after = picture(window)
                        #expect(bytes(after) != bytes(before) && blacks(after) == [], "\(note) \(theme.name)")
                    }
                }
            }
        }
    }
    /// 垫上设置窗的页面底。名字要在 `body` 里取，直接写在 `NSHostingView(rootView:)` 里的不会跟着换。
    private struct OnPage<Content: View>: View { let content: Content; var body: some View { content.background(.page) } }
    func page(_ content: some View, _ size: CGSize? = CGSize(width: 636, height: 560)) -> NSWindow { window(OnPage(content: content), size) }
    func window(_ view: some View, _ size: CGSize? = nil) -> NSWindow {
        let content = NSHostingView(rootView: view)
        return UnseenWindow(content, size: size ?? content.fittingSize)
    }

    // MARK: 设置

    /// - Parameter isFormal: 正式清单里的插件一个不少。
    func launch(isFormal: Bool = false, extra: [any Component.Type] = []) throws -> Composition {
        let formal = (isFormal ? Composition.registrations : Composition.registrations(only: "capture")).map { registration in
            var registration = registration   // 假组件借用了正式编号的，正式的那个让位
            registration.components.removeAll { type in extra.contains { $0.manifest.id == type.manifest.id } }
            return registration
        }
        let registrations = formal + [Registration(plugin: "theme", components: [Shelf.self] + extra)]
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder.appending(path: "Data"),
                              permissions: NoPermissions(), focus: FakeDesk().focus, registrar: NoKeys(), secrets: ProviderBench.Drawer(), registrations: registrations,
                              plugins: Composition.plugins(from: Composition.pluginHeaders + [PluginManifest(id: "theme", title: "架子", symbol: "tray", components: [])], registrations))
        app.useSystemKeys()
        return app
    }
    func settings(_ app: Composition, height: CGFloat = 560, _ change: (SidebarModel) -> Void) -> NSWindow {
        let model = app.makeSettings(autosaveName: "").model
        change(model)
        return window(PopdoSettingsView(model: model) { _ in }.shortcutControls(app.shortcuts), CGSize(width: 820, height: height))
    }

    @Test func 设置窗的每一页() async throws {
        let app = try launch(isFormal: true)
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        let pages = app.makeSettings(autosaveName: "").model.entries.map(\.id)
        #expect(Set(pages).isSuperset(of: ["general", "hotkeys", "permissions", "running"] + Composition.plugins.map(\.id.rawValue)))
        for page in pages { await check("设置-\(page)", isFull: true) { settings(app) { $0.open(page) } } }
        await check("设置-查不到") { settings(app) { $0.open("general"); $0.query = "没有这个词" } }
        await check("设置-筛选") { settings(app) { $0.open("general"); $0.filter = .enabled } }
        await check("功能总页") { page(FeaturesPage(model: app.pluginCenter) {}) }
        let plugin = try #require(app.pluginCenter.plugins.first)
        await check("选择功能") { window(ChooseComponentsView(plugin: plugin) { _ in }) }
        // 选中底只在键盘焦点在时画，窗口不上屏就没有焦点，所以直接画一行。
        await check("选中的行") { page(SettingsRow(.component, "区域截图", symbol: "crop") { StatusMark(.warning, "没有生效") }.row("a", RowCursor(current: "a") { _ in }).frame(width: 588), nil) }
    }
    /// 列表自带的系统底两边都不会变，「换过去与直接建一样」查不出来，所以单独比它和面板的底。
    @Test(.enabled(if: Gallery.current == nil, "只出图")) func 选择功能的列表露出面板的底() throws {
        let app = try launch()
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        let plugin = try #require(app.pluginCenter.plugins.first)
        func list(in view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(list).first }
        for theme in Theme.all {
            for look in [NSAppearance.Name.aqua, .darkAqua] {
                try themed(theme) {
                    let window = window(ChooseComponentsView(plugin: plugin) { _ in })
                    window.appearance = NSAppearance(named: look)
                    let image = picture(window), frame = window.contentView!.superview!, scroll = try #require(list(in: window.contentView!))
                    let area = scroll.convert(scroll.bounds, to: frame), height = frame.bounds.height
                    func color(_ x: CGFloat, _ y: CGFloat) -> [UInt8] { pixel(image, Int(x * 2), Int((frame.isFlipped ? y : height - y) * 2)) }
                    let y = area.midY, inside = color(area.maxX - 8, y), outside = color(area.maxX + 8, y)
                    #expect(area.width > 300 && inside == outside, "\(theme.id) \(look.rawValue)：列表里 \(inside)，面板 \(outside)")
                }
            }
        }
    }
    @Test func 快捷键页的几种样子与两张面板() async throws {
        let app = try launch(), model = app.shortcuts
        model.start(); defer { model.stop() }
        func shown() -> NSWindow { page(ShortcutsPage(model: model)) }
        model.selection = try #require(model.categories.first?.rows.first?.id); await check("快捷键-选中") { shown() }
        model.query = "没有这个词"; await check("快捷键-查不到") { shown() }; model.query = ""
        await check("快捷键-固定按键") { page(FixedKeysPage(groups: model.fixed) {}) }   // 直接画：换窗口时页面会退回主列表
        let s = KeyCombo(1, [.control, .command]), j = KeyCombo(38, [.control, .command]), items = [
            ShortcutBatch.Item(id: "a", title: "区域截图", symbol: "crop", old: s, new: j), .init(id: "b", title: "窗口截图", symbol: "macwindow", old: nil, new: s, failure: "「搜索」在用"),
            .init(id: "c", title: "全屏截图", symbol: "display", old: j, new: nil), .init(id: "d", title: "钉住", symbol: "pin", old: j, new: s, failure: "系统在用")]
        await check("恢复默认") { window(ShortcutBatchView(model: model, batch: ShortcutBatch(kind: .defaults, changes: [:], items: items))) }
        await check("应用预设") { window(ShortcutPresetView(model: model, batch: ShortcutBatch(kind: .preset, changes: [:], items: items))) }
    }
    @Test func 键帽_录入中_没录成_常用键的提醒() async {
        let recorder = KeyRecorder(), n = KeyCombo(45, .command)
        func field() -> NSWindow { page(HStack { KeyField(title: "搜索", id: "a", binding: HotkeyBinding(n), recorder: recorder, menu: []) }.padding(20).frame(width: 360), nil) }
        recorder.begin("a", "搜索"); await check("录入中") { field() }
        recorder.press(n); recorder.release(); #expect(recorder.reminded == "a"); await check("常用键") { field() }
        recorder.fail("a", n, "「搜索」在用"); await check("没录成") { field() }
    }
    @Test func 首次打开() async throws {
        let app = try launch(), model = FirstRunModel(center: app.center, hotkeys: app.hotkeys, isEnabled: app.runtime.isOn, isAutomatic: { false })
        func shown() -> NSWindow { let window = window(FirstRunView(model: model) {}); window.backgroundColor = .page; return window }
        await check("首次打开") { shown() }
        model.pick(.custom); await check("首次打开-自选") { shown() }
    }
    @Test func 服务页与它的面板() async throws {
        let app = try launch(), bench = ProviderBench()
        _ = try await bench.add(.deepL, .translate, tested: true)
        _ = try await bench.add(.model, .ocr, [.name: "视觉模型", .address: "https://vision.example.invalid/v1", .model: "m"])
        #expect(bench.model.entries.count == 2)
        await check("服务页") { page(ServicesPage(bench.model, center: app.pluginCenter)) }
        bench.model.add()
        let picker = try #require(bench.model.sheet)
        await check("选类型") { window(ProviderSheet(model: bench.model, sheet: picker)) }
        _ = bench.form(.deepL, [.secret: ProviderBench.key])
        let form = try #require(bench.model.sheet)
        await check("服务表单") { window(ProviderSheet(model: bench.model, sheet: form)) }
        let google = ProviderBench([ProviderBench.plain(.google, .translate)])
        _ = google.form(.google, [:])
        let noted = try #require(google.model.sheet)
        await check("服务表单-说明") { window(ProviderSheet(model: google.model, sheet: noted)) }
    }
    /// 现在只有密钥那一格有占位字。
    @Test(.enabled(if: Gallery.current == nil, "只出图")) func 服务表单的占位字是主题的次要色() throws {
        let bench = ProviderBench()
        _ = bench.form(.model, [:])
        let window = window(ProviderSheet(model: bench.model, sheet: try #require(bench.model.sheet)))
        func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        _ = picture(window)
        try isQuiet(try #require(window.contentView.map(fields)?.first { $0.placeholderAttributedString?.string == "可不填" }), "服务表单")
    }
    @Test func 占用空间与正在运行() async throws {
        let app = try launch(), storage = StorageModel(features: app.pluginCenter, center: app.center)
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        try Data(count: 2000).write(to: app.data.directory(for: "theme.shelf").appending(path: "x"))
        storage.start(); defer { storage.stop() }
        #expect(await eventually { storage.rows.count == 1 })
        await check("占用空间") { page(StorageSection(model: storage).padding(20).frame(width: 588), nil) }
        let running = RunningModel(center: app.center, runtime: app.runtime, ledger: app.ledger, features: app.pluginCenter)
        await check("没有任务") { page(RunningPage(model: running)) }
        _ = try await app.center.start(Invocation(action: "theme.show", source: .menu)).value.get()
        running.read(); #expect(running.rows.count == 1); await check("正在运行") { page(RunningPage(model: running)) }
    }
    @Test func 逐项处理未保存内容() async throws {
        let app = try launch(), sources = (0..<4).map { _ in ContentSource() }
        let thumbnail = try sampleImage(app.ledger.host).cgImage()
        let items = zip(sources, ["登录报错.png", "贴图 2", "贴图 3", "贴图 4"]).map { source, title in
            (component: ComponentID("capture.pin"), item: UnsavedItem(id: source.current, title: title, save: { () async throws(ActionError) in if title == "贴图 2" { throw .failed(.diskFull, "") } },
                                                                      detail: "编辑中", thumbnail: title == "贴图 4" ? nil : thumbnail))
        }
        let model = UnsavedModel(items, for: .closing("截图"), in: app.center.catalog) { _ in items.map(\.item) }
        model.save(items[1].item.id); #expect(await eventually { !model.isSaving })
        model.setDiscarded(true, items[3].item.id)
        await check("逐项处理") { UnsavedSheet.makeWindow(model) }
    }

    // MARK: 搜索与提示

    @Test func 搜索面板() async throws {
        let source = ManualSource("a"), broken = ManualSource("b", order: 1)
        func panel(_ fill: (SearchPanel) -> Void = { _ in }) -> SearchPanel {
            let panel = SearchPanel(center: CommandRouter.stub(), sources: [source, broken], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil }, ask: { _ in .cancel })
            panel.layoutIfNeeded(); panel.model.open()
            let row = SearchResult(id: "1", title: "报价单.pdf", icon: .symbol("doc"), subtitle: "~/文稿", origin: "文件", level: 0, accessories: [.text("昨天"), .tag("正文")], actions: [
                .init(id: "open", title: "打开", symbol: "return", run: {}), .init(id: "show", title: "在访达中显示", symbol: "folder", key: KeyCombo(36, .command), run: {})])
            var off = item("2"); off.isDimmed = true; off.accessories = [.button("去开启")]
            source.update.last?(.finished([row, off])); broken.update.last?(.failed(.failed(.file, "磁盘没有连接")))
            fill(panel)
            panel.setFrame(CGRect(x: 0, y: 0, width: SearchLayout.width, height: SearchLayout.height(of: panel.model)), display: false)
            return panel
        }
        await check("搜索") { panel() }
        await check("搜索-动作") { panel { $0.model.toggleActions() } }
        await check("搜索-没有结果") { panel { $0.model.type("没有这个词", isComposing: false); source.update.last?(.finished([])); broken.update.last?(.finished([])) } }
    }
    /// 能输入的框，按界面里的先后。
    private func inputs(_ window: NSWindow) -> [NSTextField] {
        func find(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? view.subviews.flatMap(find) }
        return window.contentView.map(find) ?? []
    }
    /// 三套主题、浅深依次换过去，取窗口里一点的颜色，要是主题里的那一种；默认主题照旧用系统的，不该是。
    private func isThemed(_ window: NSWindow, _ name: KeyPath<Palette, RGB>, _ note: String, at places: (_ frame: NSView) throws -> [CGPoint]) throws {
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: look)
            for theme in Theme.all {
                try themed(theme) {
                    LookState.refresh(window)
                    let image = picture(window), frame = try #require(window.contentView?.superview), wanted = (look == .aqua ? theme.light : theme.dark)[keyPath: name].nsColor
                    let parts = [wanted.redComponent, wanted.greenComponent, wanted.blueComponent].map { UInt8(($0 * 255).rounded()) }, places = try places(frame)
                    #expect(!places.isEmpty, "\(note)")
                    for (index, place) in places.enumerated() {
                        let found = Array(pixel(image, Int(place.x * 2), Int((frame.isFlipped ? place.y : frame.bounds.height - place.y) * 2)).prefix(3))
                        #expect((found == parts) == (theme.id != "default"), "\(note) 第 \(index + 1) 处 \(theme.name) \(look.rawValue)：\(found)")
                    }
                }
            }
        }
    }
    /// 字上面 2 点的地方，字与占位字都碰不到。
    private func edge(of field: NSTextField, in frame: NSView) -> CGPoint {
        let text = frame.convert(field.cell!.drawingRect(forBounds: field.bounds), from: field)
        return CGPoint(x: text.midX, y: frame.isFlipped ? text.minY - 2 : text.maxY + 2)
    }
    @Test(.enabled(if: Gallery.current == nil, "只出图")) func 服务表单的输入框跟主题() throws {
        let bench = ProviderBench(), form = bench.form(.model, [:])
        form.fillByHand()   // 模型一栏也是输入框
        let window = window(ProviderSheet(model: bench.model, sheet: try #require(bench.model.sheet)))
        _ = picture(window)
        #expect(inputs(window).count == 4)
        try isThemed(window, \.control, "服务表单") { frame in inputs(window).map { edge(of: $0, in: frame) } }
    }
    @Test(.enabled(if: Gallery.current == nil, "只出图")) func 快捷键页的查找框与侧栏选中的行跟主题() throws {
        let app = try launch()
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        let window = settings(app) { $0.open("hotkeys") }
        _ = picture(window)
        try isThemed(window, \.control, "查找框") { frame in inputs(window).filter { $0 is NSSearchField }.map { edge(of: $0, in: frame) } }
        // 窗口不在最前，选中的行没有焦点。名称右边空着。
        func list(in view: NSView) -> NSTableView? { view as? NSTableView ?? view.subviews.lazy.compactMap(list).first }
        try isThemed(window, \.controlStrong, "侧栏") { frame in
            let list = try #require(list(in: window.contentView!)), row = frame.convert(list.rect(ofRow: list.selectedRow), from: list)
            return [CGPoint(x: row.maxX - 24, y: row.midY)]
        }
    }
    /// 占位字要是主题的 `quiet`。用了系统的占位色时，换过去的与直接建的一样不变，`check` 查不出来，所以单独取色。
    private func isQuiet(_ field: NSTextField, _ note: String) throws {
        let window = try #require(field.window), frame = try #require(window.contentView?.superview)
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: look)
            for theme in Theme.all {
                try themed(theme) {
                    LookState.refresh(window)
                    let area = field.convert((field as? NSSearchField)?.searchTextBounds ?? field.bounds, to: frame), top = frame.isFlipped ? area.minY : frame.bounds.height - area.maxY   // 不算查找图标
                    let part = try #require(picture(window).cropping(to: CGRect(x: area.minX * 2, y: top * 2, width: area.width * 2, height: area.height * 2)))
                    let quiet = (look == .aqua ? theme.light : theme.dark).quiet.nsColor, wanted = [quiet.redComponent, quiet.greenComponent, quiet.blueComponent].map { UInt8(($0 * 255).rounded()) }
                    let found = (0..<part.height).contains { y in (0..<part.width).contains { Array(pixel(part, $0, y).prefix(3)) == wanted } }
                    #expect(found, "\(note) \(theme.name) \(look.rawValue)")
                }
            }
        }
    }
    @Test(.enabled(if: Gallery.current == nil, "只出图")) func 占位字是主题的次要色() throws {
        var runtime: StubRuntime?
        let center = CommandRouter.stub(Lens.self) { runtime = $0 }, host = try #require(runtime)
        let panel = SearchPanel(center: center, sources: [ManualSource("命令")], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil }, ask: { _ in .cancel })
        panel.layoutIfNeeded(); panel.model.open()
        let changes = center.changes.observe { [weak panel] in panel?.model.refresh() }; defer { _ = changes }
        // 换了字以后也要是。
        for (off, text) in [([], "文件、命令"), (["theme.lens"], "命令")] as [(Set<ComponentID>, String)] {
            host.off = off
            #expect(panel.field.placeholderAttributedString?.string == text)
            try isQuiet(panel.field, "搜索-\(text)")
        }

        let app = try launch()
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        let window = settings(app) { $0.open("hotkeys") }
        _ = picture(window)
        func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        for (name, text) in [("查找", "查找"), ("查找快捷键", "动作或按键")] {
            let field = try #require(window.contentView.map(fields)?.first { $0.accessibilityLabel() == name })
            #expect(field.placeholderAttributedString?.string == text && field.cell?.accessibilityPlaceholderValue() == text)
            try isQuiet(field, name)
        }
    }
    @Test func 普通提示的图标() async {
        await check("提示") { UnseenWindow(StatusStrip(NoticePanels.content(Notice(title: "已在后台继续", detail: "可以接着用别的", stays: true, key: "a"), onButton: {}, onClose: {}), kind: .notice), size: CGSize(width: 380, height: 60)) }
    }
}
