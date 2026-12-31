import AppKit
@testable import CaptureEditor
import Contracts
import Look
import Testing
import ToolkitTestSupport

/// 扮演贴图窗口。从不上屏：`isVisible` 由测试说了算，子窗口只记下来，不交给系统。
final class PinHost: NSWindow {
    private var isShown = true
    private(set) var children: [NSWindow] = [], closes = 0
    /// 按 ⌘W，或点关闭。
    var onClose: () -> Void = {}
    convenience init(_ frame: CGRect) {
        self.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        isReleasedWhenClosed = false
    }
    override var isVisible: Bool { isShown }
    override func addChildWindow(_ child: NSWindow, ordered place: NSWindow.OrderingMode) { children.append(child); child.parent = self }
    override func removeChildWindow(_ child: NSWindow) { children.removeAll { $0 === child }; child.parent = nil }
    override func performClose(_ sender: Any?) { closes += 1; onClose() }
    /// 藏起或回来，系统随后发通知。`dropping` 是系统没有留着子窗口的情形。
    func show(_ isShown: Bool, dropping: Bool = false) {
        self.isShown = isShown
        if dropping { children.forEach(removeChildWindow) }
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self)
    }
}
/// 真的编辑组件，从贴图交来一张图；画布和贴图都从不显示，屏幕是假的。
@MainActor final class PinSpot {
    static let area = CGRect(x: 0, y: 60, width: 1440, height: 800)
    let ledger = Ledger(), files = FakeImageFiles(), clipboard = FakeClipboard(), component: EditorComponent
    let owner: Owner
    /// 正点着铅笔的这张贴图。
    private(set) var host: PinHost
    private var hosts: [ScreenTarget: PinHost] = [:], target = ScreenTarget.window(.init(number: 0, processID: 0))
    var frame: CGRect { host.frame }
    /// 屏幕还在。
    var isConnected = true
    var area = PinSpot.area
    private(set) var shown = 0

    init(_ frame: CGRect = CGRect(x: 300, y: 300, width: 200, height: 150)) throws {
        _ = NSApplication.shared
        host = PinHost(frame)
        let owner = Owner(component: "capture.editor", ledger: ledger), files = files, clipboard = clipboard
        self.owner = owner; files.owner = owner; clipboard.owner = owner
        component = try EditorComponent(context: ComponentContext(owner: owner) { id in
            switch id { case Capability.clipboard.id: clipboard as any Clipboard; case Capability.imageFiles.id: files as any ImageFiles; default: nil }
        })
        component.locate = { [weak self] target in self.flatMap { spot in spot.isConnected ? spot.hosts[target].map { ($0, spot.area) } : nil } }
        // 正式的写法再加上拿键盘；贴图是替身，挂上去也不会显示。
        component.willShowInline = { [weak self] editor in editor.bringForward = { [weak editor] in self?.shown += 1; editor?.follow() } }
        pin(host)
    }
    /// 另钉一张。
    func pin(_ host: PinHost) {
        self.host = host
        target = .window(.init(number: CGWindowID(hosts.count + 1), processID: getpid()))
        hosts[target] = host
    }
    static let picture = TestImage.make(width: 400, height: 300)
    /// 点铅笔。
    func start(_ picture: CGImage = PinSpot.picture, scale: CGFloat = 2) throws -> Task<Result<Content, ActionError>, Never> {
        let image = try ImageRef(copying: picture, scale: scale, owner: owner), call = Invocation(action: "capture.editor.inline", source: .pinInline, input: .image(image), target: target)
        return Task { [component] in do throws(ActionError) { return .success(try await component.perform(call)) } catch { return .failure(error) } }
    }
    /// 点铅笔，等画布出来。
    func open(_ picture: CGImage = PinSpot.picture, scale: CGFloat = 2) async throws -> (editor: InlineEditor, result: Task<Result<Content, ActionError>, Never>) {
        let before = shown, result = try start(picture, scale: scale)
        #expect(await eventually { self.shown == before + 1 })
        return (try #require(component.inlines.last), result)
    }
    /// 停用，并核对账上归零。
    func close() async throws {
        try await component.shutdown()
        #expect(component.inlines.isEmpty && component.unsaved.isEmpty && ledger.entries().isEmpty)
    }
}
extension InlineEditor {
    func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
        let event = NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        switch type { case .leftMouseDown: view.mouseDown(with: event); case .leftMouseDragged: view.mouseDragged(with: event); default: view.mouseUp(with: event) }
    }
    /// 在图上拖一下，坐标是图像像素。
    func draw(from: (CGFloat, CGFloat) = (40, 40), to: (CGFloat, CGFloat) = (240, 180)) { mouse(.leftMouseDown, from.0, from.1); mouse(.leftMouseDragged, to.0, to.1); mouse(.leftMouseUp, to.0, to.1) }
    private static func event(_ text: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags, _ isRepeat: Bool) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: isRepeat, keyCode: code)!
    }
    /// 按键送到键盘停着的那一扇。
    func press(_ key: Key, _ modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false) { (bar.takesKeys ? bar : panel).sendEvent(Self.event(key.text, key.rawValue, modifiers, isRepeat)) }
    func type(_ text: String) { (bar.takesKeys ? bar : panel).sendEvent(Self.event(text, 0, [], false)) }
    @discardableResult func command(_ text: String, _ modifiers: NSEvent.ModifierFlags = .command) -> Bool { (bar.takesKeys ? bar : panel).performKeyEquivalent(with: Self.event(text, 0, modifiers, false)) }
    var focus: String { bar.takesKeys ? writing != nil ? "水印文字" : (bar.firstResponder as? NSControl)?.cell?.accessibilityLabel() ?? "没有" : panel.firstResponder === view ? "画布" : "文字" }
    var plates: [NSView] { tools.subviews.filter { !$0.isHidden } }
    /// 屏幕上的位置。
    func place(_ view: NSView) -> CGRect { bar.convertToScreen(view.convert(view.bounds, to: nil)) }
}
private func image(_ result: Task<Result<Content, ActionError>, Never>) async throws -> ImageRef {
    guard case .image(let image) = try await result.value.get() else { throw ActionError.notAccepted }
    return image
}

@MainActor @Suite(.serialized) struct 贴图上直接编辑 {
    @Test func 动作只从贴图的铅笔来_收图还图() throws {
        let action = try #require(EditorComponent.manifest.actions.first { $0.id == "capture.editor.inline" })
        #expect(action.title == "编辑" && action.symbol == "pencil" && action.accepts == [.image] && action.produces == [.image] && action.entries == [.pinInline] && !action.usesTarget)
    }

    /// 半点的尺寸贴图窗口给不了，图从左上角起按自己的尺寸画，画布也得这样。
    @Test(arguments: [(400, 300, 200, 150, 1), (400, 300, 400, 300, 2), (400, 300, 60, 45, 0.3), (401, 301, 201, 151, 1), (1200, 3000, 600, 1500, 1)] as [(Int, Int, CGFloat, CGFloat, CGFloat)])
    func 画布与贴图逐点相同_没有标题栏和留白(_ size: (width: Int, height: Int, x: CGFloat, y: CGFloat, zoom: CGFloat)) async throws {
        let spot = try PinSpot(CGRect(x: 301, y: 277, width: size.x, height: size.y)), (editor, result) = try await spot.open(TestImage.make(width: size.width, height: size.height))
        #expect(editor.panel.frame == spot.frame && editor.panel.contentView!.frame == CGRect(origin: .zero, size: spot.frame.size) && editor.scroll.frame == editor.panel.contentView!.bounds)
        #expect(!editor.panel.styleMask.contains(.titled) && editor.panel.styleMask.contains(.nonactivatingPanel) && !editor.panel.hasShadow && !editor.panel.isOpaque && editor.panel.contentView?.layer?.cornerRadius == 8)
        let shown = editor.panel.convertToScreen(editor.view.convert(editor.view.bounds, to: nil))
        #expect(abs(shown.minX - spot.frame.minX) < 0.01 && abs(shown.maxY - spot.frame.maxY) < 0.01)
        #expect(abs(shown.width - CGFloat(size.width) / 2 * size.zoom) < 0.01 && abs(shown.height - CGFloat(size.height) / 2 * size.zoom) < 0.01)
        #expect(!editor.scroll.hasVerticalScroller && !editor.scroll.hasHorizontalScroller && !editor.scroll.allowsMagnification)
        editor.done(); #expect(await result.value.failure == .cancelled)
        try await spot.close()
    }

    @Test func 画一笔后完成_与编辑窗口合成的逐像素相同_画布随后收起() async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        editor.draw()
        #expect(editor.canvas.selection != nil && !editor.isClosed)
        editor.done()
        let made = try await image(result)
        #expect(made.width == 400 && made.height == 300 && made.scale == 2)
        #expect(!editor.isClosed && editor.canvas.selection == nil)              // 贴图换好之前还盖着，盖着的样子与换上的一样
        #expect(spot.component.inlines.isEmpty && spot.component.unsaved.isEmpty)
        let base = try ImageRef(copying: PinSpot.picture, scale: 2, owner: spot.owner)
        let window = EditorController(try Canvas(title: "", fileName: "", backdrop: Backdrop(base, owner: spot.owner), tool: .pen, target: nil, styles: StyleBook(), owner: spot.owner),
                                      services: .init(owner: spot.owner, clipboard: nil, files: spot.files, handoff: nil))
        for mark in editor.canvas.document.marks { window.canvas.change { $0.marks.append(mark) } }
        try await window.saveImage()
        #expect(try made.cgImage().dataProvider!.data! as Data == spot.files.saved[0].dataProvider!.data! as Data)
        #expect(TestImage.pixel(try made.cgImage(), 100, 82) != TestImage.pixel(PinSpot.picture, 100, 82))
        made.release(); window.close(); await window.finishWork()
        #expect(await eventually { editor.isClosed })
        try await spot.close()
    }

    @Test(arguments: ["按钮", "Esc", "⌘W", "画了又撤销"]) func 没有标注就完成_算取消(_ way: String) async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        switch way {
        case "按钮":
            let done = try #require(editor.tools.stops.last { $0.cell?.accessibilityLabel() == "完成" }); done.sendAction(done.action, to: done.target)
        case "Esc": editor.press(.escape, isRepeat: true); #expect(!editor.isFinishing); editor.press(.escape)
        case "⌘W":
            spot.host.onClose = { spot.host.children.forEach { $0.performClose(nil) } }   // 贴图那边就是这样回应的
            #expect(editor.command("w"))
        default: editor.draw(); #expect(editor.command("z")); editor.done()
        }
        #expect(spot.host.closes == (way == "⌘W" ? 1 : 0))
        #expect(await result.value.failure == .cancelled && editor.isClosed)
        try await spot.close()
    }
    @Test func Esc一次退一层_都没有了才是完成() async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        editor.mouse(.leftMouseDown, 20, 20); editor.mouse(.leftMouseDragged, 90, 90)
        editor.press(.escape); #expect(editor.canvas.draft == nil)
        editor.mouse(.leftMouseUp, 90, 90)
        #expect(editor.canvas.document.marks.isEmpty)
        editor.draw()
        editor.press(.escape); #expect(editor.canvas.selection == nil && !editor.isFinishing)
        editor.canvas.select(.text)
        editor.mouse(.leftMouseDown, 60, 200); editor.mouse(.leftMouseUp, 60, 200)
        #expect(editor.focus == "文字")
        editor.view.typingView?.insertText("字", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.press(.escape); #expect(editor.focus == "画布" && !editor.isFinishing)
        editor.press(.escape); editor.press(.escape); #expect(editor.isFinishing)
        try await image(result).release()
        #expect(editor.canvas.document.marks.count == 2)
        try await spot.close()
    }
    /// 主菜单收不到按键时，窗口自己认。
    @Test func 撤销重做复制自己认_复制不收起画布() async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        editor.draw()
        #expect(editor.command("z") && editor.canvas.document.marks.isEmpty)
        #expect(editor.command("Z", [.command, .shift]) && editor.canvas.document.marks.count == 1)
        #expect(editor.command("c"))
        #expect(await eventually { editor.canvas.notice?.text == "已复制" })
        #expect(await eventually { editor.plates.count == 3 })                     // 浮条比提示晚一拍出现
        #expect(spot.clipboard.writes == [.image] && spot.clipboard.image?.width == 400 && !editor.isClosed)
        #expect(!editor.command("s") && !editor.command("o") && !editor.command("0"))
        spot.clipboard.error = .failed(.clipboard, "写不进去")
        editor.command("c"); editor.done()                                        // 没复制成就留下，看得到原因
        #expect(await eventually { !editor.isFinishing && editor.canvas.notice?.text == "没有复制：写不进去" })
        editor.done(); try await image(result).release()
        try await spot.close()
    }

    @Test func 没有裁剪_按C没反应_次序同编辑窗口() async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        #expect(await eventually { editor.tools.stops.count == 12 + 1 + 8 + 3 })
        let names = editor.tools.stops.compactMap { $0.cell?.accessibilityLabel() }
        #expect(names.prefix(13) == ["选择", "画笔", "荧光笔", "马赛克", "遮挡", "箭头", "直线", "矩形", "椭圆", "文字", "编号", "水印", "完成"])
        editor.type("c"); #expect(!editor.canvas.isCropping && editor.canvas.tool == .pen)
        editor.type("a"); #expect(editor.canvas.tool == .arrow)
        editor.done(); _ = await result.value
        try await spot.close()
    }
    @Test func 第一次是画笔_之后记住上次的工具() async throws {
        let spot = try PinSpot(), (first, result) = try await spot.open()
        #expect(first.canvas.tool == .pen)
        first.canvas.select(.arrow); first.draw(); first.done()
        try await image(result).release()
        let (second, again) = try await spot.open()
        #expect(second.canvas.tool == .arrow)
        second.done(); _ = await again.value
        try await spot.close()
    }
    @Test func Tab在画布与工具条之间走_Esc先回画布() async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        #expect(editor.focus == "画布" && !editor.bar.canBecomeKey)
        editor.press(.tab); #expect(editor.focus == "选择" && editor.bar.canBecomeKey)
        editor.press(.tab); editor.press(.tab); editor.press(.space); #expect(editor.canvas.tool == .highlight)
        editor.press(.escape); #expect(editor.focus == "画布" && !editor.bar.canBecomeKey && !editor.isFinishing)
        editor.press(.tab, .shift); #expect(editor.focus == "粗")
        editor.press(.tab); #expect(editor.focus == "画布")
        editor.draw(); #expect(await eventually { editor.tools.stops.contains { $0.cell?.accessibilityLabel() == "撤销" } })
        repeat { editor.press(.tab) } while editor.focus != "撤销" && editor.focus != "画布"
        editor.press(.space)                                                       // 撤到头，按钮随即停用
        #expect(await eventually { editor.focus != "撤销" })
        editor.press(.tab); #expect(editor.focus == "选择")                         // 键盘没有丢，从头接着走
        editor.press(.escape); editor.press(.escape)
        #expect(await result.value.failure == .cancelled)
        try await spot.close()
    }

    // MARK: 状态表
    @Test func 连点铅笔_同一张只开一层_别的贴图另开() async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        editor.draw()
        #expect(await (try spot.start()).value.failure == .cancelled)
        #expect(spot.component.inlines.count == 1 && spot.shown == 2 && !editor.isClosed && editor.canvas.document.marks.count == 1)
        spot.pin(PinHost(spot.frame))                                              // 正好叠在一起的两张也各算各的
        let (other, second) = try await spot.open()
        #expect(spot.component.inlines.count == 2 && other !== editor)
        other.done(); _ = await second.value
        editor.done(); try await image(result).release()
        try await spot.close()
    }
    @Test func 找不到贴图窗口就说内容或目标失效_什么也不留() async throws {
        let spot = try PinSpot()
        spot.isConnected = false
        #expect(await (try spot.start()).value.failure == .stale && spot.shown == 0)
        spot.isConnected = true
        let result = try spot.start()                                              // 准备画布期间贴图关了
        await Task.yield(); spot.isConnected = false
        #expect(await result.value.failure == .stale && spot.shown == 0 && spot.host.children.isEmpty)
        try await spot.close()
    }
    /// 建好但从不显示的窗口也有编号。
    @Test func 只认本应用自己的窗口_编号和进程都要对() throws {
        let screen = try #require(NSScreen.screens.first), frame = CGRect(x: screen.frame.midX, y: screen.frame.midY, width: 200, height: 150)
        let window = PinHost(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let number = CGWindowID(window.windowNumber)
        let found = try #require(Placement.host(.window(.init(number: number, processID: getpid()))))
        #expect(found.window === window && found.window.frame == frame && found.area == screen.visibleFrame)
        #expect(Placement.host(.window(.init(number: number, processID: getpid() + 1))) == nil && Placement.host(.window(.init(number: .max, processID: getpid()))) == nil)
        let display = ScreenTarget.Display(id: 1, uuid: "屏", pixelWidth: 2880, pixelHeight: 1800, scale: 2)
        #expect(Placement.host(.region(frame, on: display)) == nil && Placement.host(.display(display)) == nil)
        window.setFrameOrigin(CGPoint(x: 90_000, y: 90_000))                       // 那块屏幕不在了
        #expect(Placement.host(.window(.init(number: number, processID: getpid()))) == nil)
    }
    @Test func 画布挂在贴图上_收起时先摘下() async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        #expect(spot.host.children == [editor.panel] && editor.panel.parent === spot.host)
        editor.draw(); editor.done()
        try await image(result).release()
        #expect(spot.host.children == [editor.panel])                              // 换图那一下还盖着，贴图这时藏起也带得走
        #expect(await eventually { editor.isClosed })
        #expect(spot.host.children.isEmpty && editor.panel.parent == nil && spot.host.closes == 0)
        try await spot.close()
    }
    @Test(arguments: [false, true]) func 贴图藏起再回来_画布跟着_标注和撤销都在_不抢键盘(_ dropping: Bool) async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        editor.draw(); editor.draw(from: (50, 200), to: (300, 220))
        spot.host.show(false, dropping: dropping)
        #expect(!editor.isFinishing && !editor.isClosed && spot.component.unsaved.count == 1)
        #expect(!editor.panel.canBecomeKey)                                        // 系统带它回来时先问这个，答否才不抢键盘
        spot.host.show(true)
        #expect(editor.panel.canBecomeKey)                                         // 回来以后点它仍拿得到
        #expect(spot.host.children == [editor.panel] && spot.shown == 1)            // 拿键盘只在 `bringForward` 里
        #expect(editor.canvas.document.marks.count == 2 && editor.command("z") && editor.canvas.document.marks.count == 1 && editor.command("Z", [.command, .shift]) && editor.canvas.document.marks.count == 2)
        spot.host.show(false, dropping: dropping); editor.done()                   // 藏着时也能完成
        try await image(result).release()
        #expect(await eventually { editor.isClosed })
        spot.host.show(true); #expect(spot.host.children.isEmpty)
        try await spot.close()
    }
    @Test func 贴图要提前完成_画布只当作完成_不反过来关贴图() async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        editor.draw()
        spot.host.children.forEach { $0.performClose(nil) }
        editor.panel.performClose(nil)
        try await image(result).release()
        #expect(editor.canvas.document.marks.count == 1 && spot.host.closes == 0)
        try await spot.close()
    }
    @Test func 完成后还盖着时贴图关了_画布立即收起() async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        editor.draw(); editor.done()
        try await image(result).release()
        #expect(!editor.isClosed)
        spot.host.close()
        #expect(editor.isClosed && spot.host.children.isEmpty && editor.panel.parent == nil)
        try await spot.close()
    }
    /// 贴图本该等画布完成；万一没等，也不留孤窗。
    @Test func 编辑中贴图直接关了_标注照样交还_没合成出来就结束() async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        editor.draw()
        spot.host.close()
        #expect(spot.host.children.isEmpty && editor.host == nil && editor.isFinishing)
        try await image(result).release()
        spot.pin(PinHost(spot.frame))
        let (other, failed) = try await spot.open()
        other.draw(); other.canvas.backdrop.base.release()
        spot.host.close()
        #expect(await failed.value.failure == .stale && other.isClosed)
        try await spot.close()
    }
    /// 分辨率变了，贴图会自己收回可见区域。
    @Test func 贴图被挪走或改了大小_当作完成() async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        editor.draw()
        spot.host.setFrameOrigin(CGPoint(x: 310, y: 300))
        #expect(editor.isFinishing)
        try await image(result).release()
        let (other, again) = try await spot.open()
        #expect(other.panel.frame == spot.frame && other.panel.frame.minX == 310)
        spot.host.setContentSize(CGSize(width: 100, height: 75))
        #expect(other.isFinishing)
        #expect(await again.value.failure == .cancelled)
        try await spot.close()
    }
    @Test func 外接屏断开_当作完成_正画着的一笔也算_别的屏变了不理会() async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        editor.mouse(.leftMouseDown, 40, 40); editor.mouse(.leftMouseDragged, 200, 150)
        func change() { NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp) }
        change(); #expect(!editor.isFinishing)
        spot.isConnected = false
        change(); #expect(editor.isFinishing)
        try await image(result).release()
        #expect(editor.canvas.document.marks.count == 1)
        try await spot.close()
    }
    @Test func 合成失败_画布和标注都留着_工具条旁说明原因_还能再完成() async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        editor.draw()
        editor.canvas.backdrop.base.release()                                      // 底图没了，合成必然失败
        editor.done()
        #expect(await eventually { !editor.isFinishing })
        #expect(editor.canvas.notice?.isFailure == true && editor.canvas.notice?.text.hasPrefix("没有完成：") == true && editor.canvas.document.marks.count == 1 && !editor.isClosed)
        #expect(await eventually { editor.tools.subviews.contains { $0 is NoticeBar } })
        #expect(spot.component.unsaved.count == 1)
        editor.done(); #expect(editor.isFinishing)
        #expect(await eventually { !editor.isFinishing })
        result.cancel(); #expect(await result.value.failure == .cancelled)
        try await spot.close()
    }
    @Test func 停用时未完成的标注列入未保存项_保存只标记_停用后放得干净() async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        #expect(spot.component.unsaved.isEmpty)
        editor.draw()
        let item = try #require(spot.component.unsaved.first)
        #expect(item.detail == "编辑中" && item.thumbnail != nil && item.title == "图片 1")
        spot.files.error = .failed(.diskFull, "满了")
        await #expect(throws: ActionError.failed(.diskFull, "满了")) { try await item.save() }
        #expect(spot.component.unsaved.first?.id == item.id)
        spot.files.error = nil
        try await item.save()
        #expect(spot.component.unsaved.isEmpty && item.savedLocation() != nil && spot.files.saved.map(\.width) == [400] && !editor.isClosed)
        editor.draw(from: (50, 200), to: (300, 220))
        #expect(spot.component.unsaved.count == 1)
        try await spot.component.shutdown()
        #expect(await result.value.failure == .cancelled && editor.isClosed)
        try await spot.close()
    }
    @Test func 用完放得掉() async throws {
        weak var editor: InlineEditor?, canvas: Canvas?, panel: InlinePanel?, bar: InlineBar?
        try await {
            let spot = try PinSpot(), (opened, result) = try await spot.open()
            editor = opened; canvas = opened.canvas; panel = opened.panel; bar = opened.tools
            opened.press(.tab); opened.press(.escape); opened.draw(); opened.done()
            try await image(result).release()
            #expect(await eventually { opened.isClosed })
            try await spot.close()
        }()
        #expect(await eventually { editor == nil && canvas == nil && panel == nil && bar == nil })
    }

    // MARK: 工具条
    @Test func 工具条在下方_选择时没有样式行_工具那一行不动() async throws {
        let spot = try PinSpot(), (editor, result) = try await spot.open()
        #expect(await eventually { editor.plates.count == 2 })
        let main = editor.place(editor.plates[0]), style = editor.place(editor.plates[1])
        #expect(main.minX == 300 && main.maxY == spot.frame.minY - 8 && main.height == 44 && style.minX == 300 && style.maxY == main.minY - 6 && style.height == 42)
        #expect(editor.bar.frame == main.union(style))
        editor.canvas.select(Tool.select)
        #expect(await eventually { editor.plates.count == 1 })
        #expect(editor.place(editor.plates[0]) == main && editor.bar.frame == main)
        editor.canvas.select(.mosaic)
        #expect(await eventually { editor.plates.count == 2 && editor.place(editor.plates[1]).width != style.width })
        #expect(editor.place(editor.plates[0]) == main && editor.bar.frame.width == max(main.width, editor.place(editor.plates[1]).width))
        editor.done(); _ = await result.value
        try await spot.close()
    }
    @Test func 避让_下方放不下到上方_再不行收进屏内_靠边不出屏() {
        let area = CGRect(x: 0, y: 60, width: 1440, height: 800), sizes = [CGSize(width: 560, height: 44), CGSize(width: 400, height: 42)]
        func rows(_ image: CGRect, _ sizes: [CGSize] = sizes) -> [CGRect] { InlineLayout.rows(sizes, reserving: 92, beside: image, in: area) }
        #expect(rows(CGRect(x: 100, y: 300, width: 200, height: 100)) == [CGRect(x: 100, y: 248, width: 560, height: 44), CGRect(x: 100, y: 200, width: 400, height: 42)])
        let low = CGRect(x: 100, y: 159, width: 200, height: 100)
        #expect(rows(low) == [CGRect(x: 100, y: 267, width: 560, height: 44), CGRect(x: 100, y: 317, width: 400, height: 42)])
        #expect(rows(low, [sizes[0]]) == [rows(low)[0]])                             // 样式行收起时不换边
        let tall = CGRect(x: 1300, y: 70, width: 100, height: 780)
        #expect(rows(tall) == [CGRect(x: 880, y: 108, width: 560, height: 44), CGRect(x: 1040, y: 60, width: 400, height: 42)] && rows(tall, [sizes[0]])[0] == rows(tall)[0])
        #expect(rows(CGRect(x: -500, y: 300, width: 600, height: 100)).allSatisfy { $0.minX == 0 })
    }
}
extension Result {
    fileprivate var failure: Failure? { if case .failure(let error) = self { error } else { nil } }
}
