import AppKit
@testable import CaptureShot
import Contracts
@testable import Popdo
@testable import Selection
import StillCapture
import Testing

/// 左半红、右半蓝的固定画面，不碰真实屏幕。
private struct TwoTone: StillCapture {
    func checkAccess() throws(ActionError) {}
    func canExcludeOwnWindows() async throws(ActionError) -> Bool { true }
    func windows(on display: ScreenTarget.Display) async throws(ActionError) -> [WindowCandidate] { [] }
    func capture(_ target: ScreenTarget) async throws(ActionError) -> CapturedFrame {
        guard case .display(let display) = target,
              let context = CGContext(data: nil, width: display.pixelWidth, height: display.pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw .stale }
        let half = display.pixelWidth / 2
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: half, height: display.pixelHeight))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); context.fill(CGRect(x: half, y: 0, width: half, height: display.pixelHeight))
        return CapturedFrame(image: context.makeImage()!, scale: display.scale)
    }
}

/// 真实存盘，只是写得很慢：位置选定、文件写好之后再等 `hold` 才算完。
@MainActor private final class SlowFiles: ImageFiles {
    private let real: SystemImageFiles, hold: () async -> Void
    init(_ real: SystemImageFiles, hold: @escaping () async -> Void) { self.real = real; self.hold = hold }
    func pick() async throws(ActionError) -> ImageRef { try await real.pick() }
    func load(_ file: FileRef) async throws(ActionError) -> ImageRef { try await real.load(file) }
    func save(_ image: ImageRef, suggestedName: String) async throws(ActionError) -> FileRef { try await save(image, suggestedName: suggestedName) {} }
    func save(_ image: ImageRef, suggestedName: String, onChosen: @escaping @MainActor () -> Void) async throws(ActionError) -> FileRef {
        let file = try await real.save(image, suggestedName: suggestedName, onChosen: onChosen)
        await hold()
        return file
    }
}

/// 在跑着的应用里走完整条链路：真实的装配、路由、选区界面、剪贴板编码与存盘。只有屏幕内容、授权与剪贴板的名字是假的。
@MainActor @Suite(.serialized, .ownsScreen) final class 截图接入 {
    private let name = "PopdoTests-\(UUID().uuidString)", folder = temporaryFolder()
    private lazy var pasteboard = NSPasteboard(name: .init(name))
    private let shell = RecordingShell(), permissions = NoPermissions()
    /// 保存面板的替身；nil 即弹出真的面板。
    private var choose: ((NSSavePanel) async -> URL?)?
    /// 位置选定之后、保存完成之前要等的事。
    private var writing: () async -> Void = {}
    private var app: Composition!
    /// 真的焦点账：用例要看前台有没有被抢走。保存面板与动作记在同一份上。
    private let focus = FocusKeeper()
    /// 假屏有多宽，点。窄到放不下才有「更多」。
    private var width: CGFloat = 600

    init() {
        permissions.granted = [.screenCapture]
        pasteboard.clearContents()
        pasteboard.setString("旧内容", forType: .string)
        let fakes = Registration(services: { [unowned self] app in
            let center = SelectionCenter(capture: TwoTone(), curtain: app.curtain, events: app.systemEvents, environment: SelectionEnvironment(
                screens: { [unowned self] in [SelectionScreen(display: .init(id: 1, uuid: "小", pixelWidth: Int(width) * 2, pixelHeight: 800, scale: 2), frame: CGRect(x: 80, y: 80, width: width, height: 400))] },
                pointer: { .zero }, isCurrent: { _ in true }, sleep: { _ in }, windowCheck: .seconds(1)))
            app.capabilities.register(.selection) { center.service(for: $0) }
            app.capabilities.register(.clipboard) { [pasteboard] in SystemClipboard(owner: $0, pasteboard: pasteboard) }
            app.capabilities.register(.imageFiles) { [weak self, focus] in
                SlowFiles(SystemImageFiles(owner: $0) { [weak self] in if let choose = self?.choose { await choose($0) } else { await Prompt.show($0, focus: focus) } }) { [weak self] in await self?.writing() }
            }
        })
        app = Composition(shell: shell, defaults: .fresh, dataFolder: folder, permissions: permissions, focus: focus, registrations: [fakes, .shot],
                          plugins: Composition.plugins(from: Composition.pluginHeaders, [.shot]))
    }
    deinit {
        NSPasteboard(name: .init(name)).releaseGlobally()
        try? FileManager.default.removeItem(at: folder)
    }
    private var panel: OverlayPanel? { NSApp.windows.lazy.compactMap { $0 as? OverlayPanel }.first { $0.isVisible } }
    private var toolbar: ShotToolbar? { panel?.overlay.toolbar?.subviews.lazy.compactMap { $0 as? ShotToolbar }.first }
    private func button(_ id: String) -> ToolButton? {
        func find(_ view: NSView) -> ToolButton? { (view as? ToolButton).flatMap { $0.identifier?.rawValue == id ? $0 : nil } ?? view.subviews.lazy.compactMap(find).first }
        return toolbar.flatMap(find)
    }
    /// 直接触发，不经鼠标。
    private func trigger(_ id: String) throws { let button = try #require(button(id)); _ = button.sendAction(button.action, to: button.target) }
    /// 第一步：触发；第二步：选好（空格从中央开始，600×400 像素）。
    private func open() async throws -> Task<Result<Content, ActionError>, Never> {
        let task = try app.center.start(Invocation(action: "capture.shot.region", source: .hotkey))
        try #require(await eventually { panel?.isKeyWindow == true })
        press(49, " ", in: panel!)
        try #require(await eventually { toolbar != nil })
        panel!.contentView!.layoutSubtreeIfNeeded()
        return task
    }
    private func tab(to id: String) {
        for _ in 0..<12 where (panel?.firstResponder as? ToolButton)?.identifier?.rawValue != id { press(48, "\t", in: panel!) }
    }
    /// 等到终态；等不到就取消，免得选区层一直盖着屏幕、别的测试也跟着卡住。
    private func finish(_ task: Task<Result<Content, ActionError>, Never>) async throws(ActionError) {
        var result: Result<Content, ActionError>?
        Task { result = await task.value }
        if !(await eventually { result != nil }) { Issue.record("动作迟迟没有结束"); task.cancel() }
        _ = try await task.value.get()
    }
    private func isCancelled(_ task: Task<Result<Content, ActionError>, Never>) async -> Bool {
        do throws(ActionError) { try await finish(task); return false } catch { if error != .cancelled { Issue.record(error) }; return error == .cancelled }
    }
    private func check(_ data: Data?) throws {
        let bytes = try #require(data), source = try #require(CGImageSourceCreateWithData(bytes as CFData, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 600 && image.height == 400)
        #expect(pixel(image, 299, 200) == [255, 0, 0, 255] && pixel(image, 300, 200) == [0, 0, 255, 255])   // 正中分界不差一个像素
    }

    @Test func 登记后菜单里有五个截图动作_查看时不创建实例() {
        #expect(app.center.catalog.conflicts.isEmpty)
        let menu = NSMenu()
        StatusMenu(center: app.center, shortcut: { _ in nil }).menuNeedsUpdate(menu)
        #expect(menu.tools?.titles.split(separator: "-").contains(["区域截图", "窗口截图", "全屏截图", "3 秒后区域截图", "5 秒后区域截图"]) == true)
        #expect(menu.entries.allSatisfy { $0.image != nil })
        #expect(app.runtime.liveInstance(of: "capture.shot") == nil && permissions.asked == 0)
        #expect(app.center.catalog.plugin("capture")?.title == "截图" && Composition.plugins.contains { $0.id == "capture" })
        #expect(app.center.catalog.plugin("capture")?.symbol == ShotComponent.manifest.symbol)   // 侧栏与组件行画的是同一个图标
    }

    @Test func 三步复制_剪贴板只写一次_不抢前台_写入的就是选中的像素() async throws {
        let front = NSWorkspace.shared.frontmostApplication, before = pasteboard.changeCount
        let task = try await open()
        #expect(NSWorkspace.shared.frontmostApplication == front)
        press(36, "\r", in: panel!)   // 第三步
        try await finish(task)
        #expect(pasteboard.changeCount == before + 1 && pasteboard.pasteboardItems?.count == 1 && pasteboard.pasteboardItems?.first?.types == [.png])
        try check(pasteboard.data(forType: .png))
        #expect(panel == nil && NSWorkspace.shared.frontmostApplication == front)
    }

    @Test func 按Esc取消_旧剪贴板原样() async throws {
        let before = pasteboard.changeCount, task = try await open()
        press(53, "\u{1b}", in: panel!)
        #expect(await isCancelled(task))
        #expect(pasteboard.changeCount == before && pasteboard.string(forType: .string) == "旧内容" && panel == nil)
    }

    /// 真实的鼠标事件，按钮在自己的事件循环里收到松手。
    private func click(_ button: ToolButton) {
        let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: button.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
        }
    }

    /// 选区层在按钮的事件循环当中关掉，不能崩溃。
    @Test func 鼠标点取消与点复制都有效() async throws {
        for id in ["cancel", "copy"] {
            let task = try await open()
            try click(#require(button(id)))
            if id == "cancel" { #expect(await isCancelled(task) && pasteboard.string(forType: .string) == "旧内容") } else { try await finish(task); try check(pasteboard.data(forType: .png)) }
            #expect(panel == nil)
        }
    }

    @Test func 键盘打开更多菜单_菜单在选区层之上_停用时一起收起() async throws {
        width = 240
        let task = try await open()
        tab(to: "more")
        var level: NSWindow.Level?, titles: [String] = []
        // 菜单开着时主线程在它自己的循环里，用定时器看一眼再停用。
        RunLoop.main.add(Timer(timeInterval: 0.2, repeats: false) { [app, unowned self] _ in
            MainActor.assumeIsolated {
                level = NSApp.windows.filter { $0.isVisible && !($0 is OverlayPanel) && String(describing: type(of: $0)).contains("Menu") }.map(\.level).max()
                titles = button("more")?.menu?.items.filter { !$0.isSeparatorItem }.map(\.title) ?? []
                Task { try? await app!.runtime.disable(["capture.shot"]) }
            }
        }, forMode: .eventTracking)
        let overlay = panel!.level
        // 在事件循环里按，不在测试的任务里按：菜单收起之前那个任务不返回，停用也就轮不到执行。真实按键走的也是事件循环。
        RunLoop.main.perform { [unowned self] in MainActor.assumeIsolated { press(49, " ", in: panel!) } }
        #expect(await isCancelled(task))
        #expect(try #require(level) >= overlay && titles == ["3 秒后重拍", "5 秒后重拍"])
        #expect(await eventually { app.ledger.entries(of: "capture.shot").isEmpty } && panel == nil)
    }

    @Test func 保存到不能写的位置_说明原因_工具栏还在_点重试换个位置成功() async throws {
        let task = try await open()
        var isHidden: [Bool] = [], names: [String] = []
        let wrong = folder.appending(path: "没有这个文件夹/图.png")
        var places = [wrong, wrong, folder.appending(path: "图.png")]
        choose = { [unowned self] in isHidden.append(panel == nil); names.append($0.nameFieldStringValue); return places.removeFirst() }
        try trigger("save")
        #expect(await eventually { toolbar?.status != nil } && panel?.isKeyWindow == true)
        panel!.contentView!.layoutSubtreeIfNeeded()
        try click(#require(button("dismiss")))                           // 浮条在自己按钮的事件循环当中撤掉
        #expect(await eventually { toolbar?.status == nil } && button("copy") != nil && panel?.isKeyWindow == true)
        try trigger("save")
        #expect(await eventually { toolbar?.status == .failed("没有保存：存不到这里，换个文件夹", again: .save) } && panel?.isKeyWindow == true)
        #expect(button("copy")?.isHiddenOrHasHiddenAncestor == false && button("save")?.isHiddenOrHasHiddenAncestor == false)
        panel!.contentView!.layoutSubtreeIfNeeded()
        try click(#require(button("again")))
        try await finish(task)
        try check(try Data(contentsOf: folder.appending(path: "图.png")))
        #expect(isHidden == [true, true, true] && names.allSatisfy { $0.wholeMatch(of: /截图 \d{4}-\d\d-\d\d \d\d\.\d\d\.\d\d/) != nil })
        #expect(pasteboard.string(forType: .string) == "旧内容" && panel == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".partial") }.isEmpty)
    }

    /// 真实按键：先经主菜单与窗口，再到工具栏。
    @Test func 菜单没打开时按保存键_选定前不起作用_选定后存成文件() async throws {
        var asked = 0
        choose = { [unowned self] _ in asked += 1; return folder.appending(path: "图.png") }
        let task = try app.center.start(Invocation(action: "capture.shot.region", source: .hotkey))
        try #require(await eventually { panel?.isKeyWindow == true })
        press(1, "s", .command, in: panel!)
        try await Task.sleep(for: .milliseconds(50))
        #expect(asked == 0 && panel?.isKeyWindow == true)
        press(49, " ", in: panel!)
        try #require(await eventually { toolbar != nil })
        panel!.contentView!.layoutSubtreeIfNeeded()
        press(1, "s", .command, in: panel!)
        try await finish(task)
        #expect(asked == 1 && panel == nil && pasteboard.string(forType: .string) == "旧内容")
        try check(try Data(contentsOf: folder.appending(path: "图.png")))
    }

    /// 面板已关、文件还在写的时候，本应用一扇窗口都没有，激活只会让用户的按键没有去处。
    @Test func 位置选定后还在写文件时再按截图键_不抢前台() async throws {
        // 应用显示过普通窗口之后，激活才会当场生效；没有这一步，抢了前台也看不出来。
        let window = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 200, height: 100), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        NSApp.comeForward(); window.makeKeyAndOrderFront(nil)
        #expect(await eventually { isInFront })
        window.close()
        await OwnsScreen.stepBack()

        let task = try await open()
        var isWriting = false, mayFinish = false, said: [String] = []
        writing = { isWriting = true; _ = await eventually { mayFinish } }
        choose = { [folder] _ in folder.appending(path: "图.png") }
        try #require(app.runtime.liveInstance(of: "capture.shot") as? ShotComponent).remind = { said.append($0) }
        try trigger("save")
        try #require(await eventually { isWriting })
        #expect(!isInFront && panel == nil)
        _ = try app.center.start(Invocation(action: "capture.shot.region", source: .hotkey))
        let other = try app.center.start(Invocation(action: "capture.shot.window", source: .hotkey))
        #expect(await isCancelled(other) && said == ["先完成这次截图"])
        try await Task.sleep(for: .milliseconds(500))                                          // 激活要等系统转一圈才看得出来
        #expect(!isInFront && panel == nil && !mayFinish)
        mayFinish = true
        try await finish(task)
        try check(try Data(contentsOf: folder.appending(path: "图.png")))
    }

    /// 弹出真的保存面板。它的层级低于选区层，不让开就会被压住。
    @Test func 真的保存面板出现时选区层已让开_取消后带着键盘回来() async throws {
        let task = try await open()
        try trigger("save")
        func saving() -> NSSavePanel? { NSApp.windows.lazy.compactMap { $0 as? NSSavePanel }.first { $0.isVisible } }
        try #require(await eventually { saving() != nil })
        #expect(panel == nil)
        _ = try app.center.start(Invocation(action: "capture.shot.region", source: .hotkey))   // 再按截图键，选区也不盖上来
        #expect(panel == nil && app.center.sessions.count == 1)
        await OwnsScreen.stepBack()                                                            // 用户去别的应用看了一眼
        #expect(!isInFront)
        _ = try app.center.start(Invocation(action: "capture.shot.region", source: .hotkey))
        #expect(await eventually { isInFront && saving()?.isKeyWindow == true })          // 面板回到最前
        saving()?.cancel(nil)
        #expect(await eventually { panel?.isKeyWindow == true && toolbar?.isBusy == false } && toolbar?.status == nil)   // 忙的时候按回车不算数
        press(36, "\r", in: panel!)
        try await finish(task)
        try check(pasteboard.data(forType: .png))
    }
}

/// 正式登记的截图、OCR、翻译与录制全开着时工具条摆成什么样。窗口不上屏，也不真的截、不真的录。
@MainActor @Suite(.serialized) final class 截图工具条 {
    private let folder = temporaryFolder(), app: Composition
    private var session: ActiveSelection?, width: CGFloat = 1024

    init() throws {
        let permissions = NoPermissions(), mine = Composition.registrations(only: "capture", "ocr", "translate", "record")
        permissions.granted = [.screenCapture]
        app = Composition(defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder.appending(path: "Data"), permissions: permissions,
                          registrations: mine, plugins: Composition.plugins(from: Composition.pluginHeaders, mine))
        try app.runtime.enable(Set(mine.flatMap(\.components).map { $0.manifest.id }))
        let center = SelectionCenter(capture: TwoTone(), curtain: app.curtain, events: app.systemEvents, environment: SelectionEnvironment(
            screens: { [unowned self] in [SelectionScreen(display: .init(id: 1, uuid: "小", pixelWidth: Int(width) * 2, pixelHeight: 1440, scale: 2), frame: CGRect(x: 0, y: 0, width: width, height: 720))] },
            pointer: { .zero }, isCurrent: { _ in true }, sleep: { _ in }, windowCheck: .seconds(1), isUnseen: true))
        app.capabilities.register(.selection) { [weak self] in Spy(center.service(for: $0)) { self?.session = $0 } }
        app.center.onFailure = { Issue.record("不该弹窗：\($0) \($1)") }
    }
    isolated deinit { session?.close(); try? FileManager.default.removeItem(at: folder) }
    @MainActor private final class Spy: SelectionService {
        let real: any SelectionService, seen: (ActiveSelection) -> Void
        init(_ real: any SelectionService, _ seen: @escaping (ActiveSelection) -> Void) { self.real = real; self.seen = seen }
        func begin(_ options: SelectionOptions) async throws(ActionError) -> any SelectionSession {
            let session = try await real.begin(options)
            seen(session as! ActiveSelection)
            return session
        }
    }
    private var overlay: OverlayView? { session?.stages.first?.view }
    /// 选好画板 Capture 上的那一块。
    private func open() async throws -> Task<Result<Content, ActionError>, Never> {
        session = nil
        let task = try app.center.start(Invocation(action: "capture.shot.region", source: .hotkey))
        try #require(await eventually { session?.toolbar != nil })
        overlay!.send(.down(CGPoint(x: 876, y: 424))); overlay!.send(.dragged(CGPoint(x: 1816, y: 664))); overlay!.send(.up)
        overlay!.layoutSubtreeIfNeeded()
        return task
    }
    private var buttons: [ToolButton] {
        func find(_ view: NSView) -> [ToolButton] { view.isHidden ? [] : (view as? ToolButton).map { [$0] } ?? view.subviews.flatMap(find) }
        return overlay?.toolbar.map(find) ?? []
    }
    private static let tools = ["画笔", "荧光笔", "马赛克", "遮挡", "箭头", "直线", "矩形", "椭圆", "文字", "编号", "水印", "裁剪", "OCR", "翻译", "钉住", "长截图", "录屏", "录动图", "保存…", "3 秒后重拍", "5 秒后重拍"]

    @Test(arguments: [1024.0, 1280]) func 全部组件开着_都摆在外面_次序照规格_没有更多(_ width: Double) async throws {
        self.width = width
        try await app.runtime.disable(["capture.shelf"])   // 画板上没有拖放架，它另查
        let task = try await open(), bar = try #require(overlay?.toolbar)
        #expect(buttons.map(\.toolTip) == Self.tools + ["取消（Esc）", "复制（⏎）"])
        #expect(bar.frame.width <= 1004 && overlay!.bounds.insetBy(dx: 10, dy: 10).contains(bar.frame), "\(bar.frame)")
        session?.close()
        _ = await task.value
    }
    /// 默认关的拖放架开了，多一个按钮，排在「钉住」后面：1024 宽放不下，两个延时重拍收进「更多」；1280 宽都还在外面。
    @Test(arguments: [(1024.0, 1004.0), (1280, 1015)]) func 拖放架也开着_排在钉住后面_窄屏重拍收进更多(_ width: Double, _ most: Double) async throws {
        self.width = width
        var tools = Self.tools
        tools.insert("放上拖放架", at: try #require(tools.firstIndex(of: "钉住")) + 1)
        if width == 1024 { tools = tools.dropLast(2) + ["更多"] }
        let task = try await open(), bar = try #require(overlay?.toolbar)
        #expect(buttons.map(\.toolTip) == tools + ["取消（Esc）", "复制（⏎）"])
        #expect(bar.frame.width <= most && overlay!.bounds.insetBy(dx: 10, dy: 10).contains(bar.frame), "\(bar.frame)")
        session?.close()
        _ = await task.value
    }
}
