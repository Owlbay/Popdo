import AppKit
@testable import CapturePin
import Contracts
import Testing
import ToolkitTestSupport

@MainActor @Suite(.serialized) struct 贴图 {
    let table: Table
    var bench: Bench { table.bench }
    init() throws { table = try Table() }
    static let pair = [TextLine("Token expired.", translation: "令牌已过期。"), TextLine("Retry later.", translation: "请稍后重试。")]

    // MARK: PIN-01

    @Test func 图片文字双语各开一扇浮窗_并排在普通窗口上方_不抢键盘() async throws {
        let image = try await table.image(), text = try await table.pin(.text("第一行\n第二行")), both = try await table.pin(.lines(Self.pair))
        #expect(table.windows.count == 3)
        for pin in [image, text, both] {
            #expect(pin.panel.level == .floating && pin.panel.styleMask.contains(.nonactivatingPanel) && !pin.panel.isKeyWindow && !pin.panel.canBecomeMain)
            #expect(table.left.visible.contains(pin.panel.frame))
        }
        for (a, b) in [(image, text), (image, both), (text, both)] { #expect(!a.panel.frame.intersects(b.panel.frame)) }
        #expect(image.panel.frame.size == CGSize(width: 100, height: 50))                          // 原尺寸
        #expect(NSWorkspace.shared.frontmostApplication != .current && !NSApp.isActive)
    }
    @Test func 空文字不开窗_说明原因() async throws {
        for content in [Content.text(" \n "), .lines([]), .lines([TextLine("")])] {
            await #expect(throws: ActionError.failed(.internalError, "没有可以钉住的文字")) { try await bench.run("capture.pin.pin", from: .intake, input: content) }
        }
        #expect(table.isClean)
    }
    @Test func 从剪贴板钉住_图片和文字都行_只读一次不改写() async throws {
        let board = Board()
        let app = Bench(plugin: "capture", PinComponent.self)
        app.capabilities.register(.clipboard) { board.owner = $0; return board }
        await #expect(throws: ActionError.failed(.clipboard, "剪贴板里没有可用的图片或文字，请重新拷贝")) { try await app.run("capture.pin.fromClipboard") }
        #expect(app.instance(PinComponent.self)?.pins.isEmpty == true && app.failures.count == 1)

        board.content = { owner throws(ActionError) in .image(try ImageRef(copying: TestImage.make(), scale: 2, owner: owner)) }
        try await app.run("capture.pin.fromClipboard", from: .hotkey)
        board.content = { _ in .text("剪贴板文字") }
        try await app.run("capture.pin.fromClipboard", from: .search)
        let pins = try #require(app.instance(PinComponent.self))
        #expect(pins.pins.map(\.content.kind) == [.image, .text] && board.reads == Array(repeating: [.image, .text], count: 3) && board.writes.isEmpty)
        for entry in [EntryID.intake, .service] { #expect(app.router.availability(of: "capture.pin.fromClipboard", from: entry) == .notAccepted) }   // 外部入口不能借它读剪贴板
        app.answer(.discard)
        try await app.runtime.disable(["capture.pin"])
        #expect(app.ledger.entries().isEmpty)
    }
    @Test func 读剪贴板途中停用_迟到的图不开窗() async throws {
        let board = Board(), app = Bench(plugin: "capture", PinComponent.self)
        app.capabilities.register(.clipboard) { board.owner = $0; return board }
        board.gate = Gate()
        board.content = { [ledger = app.ledger] _ throws(ActionError) in .image(try ImageRef(copying: TestImage.make(), scale: 2, owner: ledger.host)) }
        let task = try app.router.start(Invocation(action: "capture.pin.fromClipboard", source: .menu))
        #expect(await eventually { board.gate!.arrivals == 1 })
        await #expect(throws: ActionError.self) { try await app.runtime.disable(["capture.pin"]) }   // 读取卡住，如实报告
        board.gate!.open()
        #expect(await task.value == .failure(.cancelled))
        try await app.runtime.release("capture.pin")
        #expect(app.ledger.entries().isEmpty && table.windows.isEmpty && app.runtime.state(of: "capture.pin") == .off)
    }
    @Test func 截图位置有效时贴在原处_那块屏不在了就按普通贴图摆放() async throws {
        let region = CGRect(x: 100, y: 200, width: 200, height: 100)
        let exact = try await table.image(at: .region(region, on: table.display(table.left)))
        #expect(exact.panel.frame == CGRect(x: 60 + 50, y: 60 + 400 - 150, width: 100, height: 50))
        var gone = table.display(table.right); gone.id = 9
        let moved = try await table.image(at: .region(region, on: gone))
        #expect(table.left.visible.contains(moved.panel.frame) && !moved.panel.frame.intersects(exact.panel.frame))
        let whole = try await table.image(width: 1000, height: 600, scale: 1, at: .display(table.display(table.right)))   // 整屏图不盖住整块屏
        #expect(table.right.visible.contains(whole.panel.frame) && whole.panel.frame.width <= 400)
    }
    @Test func 停用来源后贴图照常可用() async throws {
        Peer.script.perform = { [bench] _, owner throws(ActionError) in
            guard let peer = bench.instance(Peer.self) else { throw .stale }
            let image = try ImageRef(copying: TestImage.make(), scale: 2, owner: owner)
            defer { image.release() }
            // 截图、编辑都以自己的工具栏为入口交接。
            return try await peer.handoff.perform("capture.pin.pin", at: .selectionToolbar, input: .image(image), version: nil, target: nil)
        }
        try await bench.run("peer.go")
        let pin = try #require(table.pins.first)
        try await bench.runtime.disable(["test.peer"])
        #expect(pin.panel.isVisible && bench.ledger.entries().flatMap(\.holders).map(\.component) == ["capture.pin"])
        try pin.choose("复制")
        #expect(await eventually { bench.clipboard.writes == [.image] })
        table.component.close(pin)
        #expect(table.isClean)
    }

    // MARK: PIN-02

    @Test func 缩放与透明度只影响显示_复制仍是原分辨率原像素() async throws {
        let pin = try await table.image()
        pin.press(24, "+", .command); try pin.choose("不透明度"); try table.slide(to: 40)
        #expect(pin.panel.zoom == 1.25 && pin.panel.frame.size == CGSize(width: 125, height: 63) && abs(pin.panel.alphaValue - 0.4) < 0.001)
        try pin.choose("复制")
        #expect(await eventually { bench.clipboard.image != nil })
        let copied = try #require(bench.clipboard.image), source = TestImage.make()
        #expect(copied.width == 200 && copied.height == 100)
        for (x, y) in [(0, 0), (9, 9), (10, 10), (99, 50), (100, 50), (199, 99)] { #expect(TestImage.pixel(copied, x, y) == TestImage.pixel(source, x, y)) }
        #expect(pin.panel.notice == "已复制")
        try pin.choose("原尺寸"); try pin.choose("不透明度"); try table.slide(to: 100); try table.press("完成")
        #expect(pin.panel.frame.size == CGSize(width: 100, height: 50) && pin.panel.alphaValue == 1)
        #expect(pin.panel.fill().first { $0.title == "原尺寸" }?.isEnabled == false)
    }
    @Test func 缩放有上下限_一直缩小也抓得到() async throws {
        let pin = try await table.image()
        for _ in 0..<40 { pin.panel.setZoom(pin.panel.zoom / 1.25) }
        #expect(pin.panel.frame.width == 40 && table.left.visible.intersects(pin.panel.frame))
        for _ in 0..<40 { pin.panel.setZoom(pin.panel.zoom * 1.25) }
        #expect(pin.panel.zoom == 8)
        pin.panel.setZoom(1.01)
        #expect(pin.panel.zoom == 1)
    }
    @Test func 缩小后够不着时收回来_图片不被裁() async throws {
        let big = try await table.image(width: 1600, height: 1000)
        big.panel.setZoom(3)
        big.panel.setFrameOrigin(CGPoint(x: table.left.visible.midX - big.panel.frame.width, y: 0))      // 只看右半边
        try big.choose("原尺寸")
        #expect(big.panel.zoom == 1 && big.panel.frame.size == CGSize(width: 800, height: 500) && big.showsWholeImage)
        #expect(big.panel.frame.minX == table.left.visible.minX && big.panel.frame.maxY == table.left.visible.maxY)

        let wide = try await table.image(width: 1600, height: 800)
        wide.panel.setZoom(2)
        wide.panel.setFrameOrigin(CGPoint(x: table.left.visible.minX - wide.panel.frame.width + 60, y: 100))
        wide.press(27, "-", .command)
        #expect(wide.panel.zoom == 1.6 && wide.showsWholeImage && PinLayout.isReachable(wide.panel.frame, in: [table.left.visible]))
    }
    @Test func 慢慢捏合或滚动也能离开和穿过原尺寸_经过时停一下() async throws {
        for step in [0.002, 0.005, 0.01, 0.019] {
            let pin = try await table.image()
            var passed: [CGFloat] = []
            func pinch(_ amount: CGFloat) { pin.board.magnify(with: Pinch(amount)); passed.append(pin.panel.zoom) }
            for _ in 0..<200 where pin.panel.zoom < 1.3 { pinch(step) }
            #expect(pin.panel.zoom >= 1.3)
            passed = []
            for _ in 0..<600 where pin.panel.zoom > 0.8 { pinch(-step) }
            #expect(pin.panel.zoom <= 0.8 && passed.count { $0 == 1 } == 1)
            for _ in 0..<600 where pin.panel.zoom < 1.3 { pinch(step) }
            #expect(pin.panel.zoom >= 1.3 && passed.count { $0 == 1 } == 2)
            table.component.close(pin)
        }
        for delta in [Int32(1), 3] {
            let pin = try await table.image()
            for _ in 0..<60 { pin.scroll(delta) }
            #expect(pin.panel.zoom > 1.2)
            for _ in 0..<120 { pin.scroll(-delta) }
            #expect(pin.panel.zoom < 0.9)
            table.component.close(pin)
        }
    }
    @Test func 很长的图能一直缩小_尺寸不会反而变大() async throws {
        let pin = try await table.image(width: 1200, height: 20000)
        let start = pin.panel.frame.size, zoom = pin.panel.zoom
        #expect(start.height <= 288)
        for _ in 0..<3 { pin.press(27, "-", .command); #expect(pin.panel.frame.width <= start.width && pin.panel.frame.height <= start.height) }
        pin.press(24, "+", .command)
        #expect(pin.panel.zoom > zoom && pin.panel.zoom < 0.05)
        for _ in 0..<3 { pin.press(27, "-", .command) }
        #expect(pin.panel.zoom == zoom && pin.panel.frame.size == start)
    }
    @Test func 文字拖角后可恢复原尺寸_来回缩放不走样() async throws {
        let pin = try await table.pin(.text((1...200).map { "第 \($0) 行" }.joined(separator: "\n"))), start = pin.panel.frame.size
        func reset() -> NSMenuItem? { pin.panel.fill().first { $0.title == "原尺寸" } }
        #expect(reset()?.isEnabled == false && start.height == 216)                      // 高度有上限
        pin.panel.stretch(to: CGSize(width: 90, height: 45), around: pin.panel.frame.origin)
        #expect(pin.panel.zoom == 1 && pin.panel.frame.size == CGSize(width: 90, height: 45) && reset()?.isEnabled == true)
        for _ in 0..<5 { pin.press(24, "+", .command) }
        for _ in 0..<5 { pin.press(27, "-", .command) }
        #expect(pin.panel.zoom == 1 && pin.panel.frame.size == CGSize(width: 90, height: 45))
        #expect(pin.press(29, "0", .command) && pin.panel.frame.size == start && reset()?.isEnabled == false)
        for _ in 0..<200 { pin.board.magnify(with: Pinch(-0.002)) }                       // 每次不足一点也跟着变
        #expect(pin.panel.zoom < 0.7 && abs(pin.panel.frame.height - start.height * pin.panel.zoom) <= 1)
    }
    @Test func 半点尺寸原样显示_不拉伸() async throws {
        let pin = try await table.image(width: 101, height: 61)
        pin.panel.contentView?.layoutSubtreeIfNeeded()
        let view = try #require(pin.panel.contentView?.subviews.first { $0 is PinImageView })
        #expect(pin.panel.frame.size == CGSize(width: 51, height: 31) && view.frame.size == CGSize(width: 50.5, height: 30.5) && view.frame.maxY == 31)
    }
    @Test func 拖角缩放_对角不动_图片等比_文字重新折行() async throws {
        let image = try await table.image(), start = image.panel.frame
        table.pointer = CGPoint(x: start.maxX, y: start.minY)
        image.mouse(.leftMouseDown, 98, 2)
        table.pointer.x += 100; table.pointer.y -= 10
        image.mouse(.leftMouseDragged, 98, 2); image.mouse(.leftMouseUp, 98, 2)
        #expect(image.panel.zoom == 2 && image.panel.frame == CGRect(x: start.minX, y: start.maxY - 100, width: 200, height: 100))
        table.pointer.x += 50
        image.mouse(.leftMouseDragged, 98, 2)                       // 已松手，不再跟着走
        #expect(image.panel.zoom == 2)

        let text = try await table.pin(.lines(Self.pair)), frame = text.panel.frame, natural = try #require(text.panel.page).size
        table.pointer = CGPoint(x: frame.minX, y: frame.minY)
        text.mouse(.leftMouseDown, 2, 2)
        table.pointer.x += frame.width - 90; table.pointer.y -= 60
        text.mouse(.leftMouseDragged, 2, 2); text.mouse(.leftMouseUp, 2, 2)
        text.panel.contentView?.layoutSubtreeIfNeeded()
        #expect(text.panel.frame.maxX == frame.maxX && text.panel.frame.maxY == frame.maxY && text.panel.frame.width == 90)
        guard case .text(let view) = text.board.body else { return #expect(Bool(false)) }
        // 接了鼠标的机器滚动条占宽度，文字按剩下的宽度折行。
        let taken = view.scrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        #expect(view.page.size.width == 90 - taken && view.page.size.height > natural.height && text.panel.zoom == 1)
    }
    @Test func 移到外屏后断开_收回仍在线的屏_隐藏着的也收() async throws {
        let shown = try await table.image(), hidden = try await table.image(width: 201, height: 101)   // 半点尺寸收回后也仍是原尺寸
        for pin in [shown, hidden] { pin.panel.setFrameOrigin(CGPoint(x: 900, y: 200)) }
        bench.events.send(.displaysChanged)
        #expect(shown.panel.frame.minX == 900)                       // 外屏还在就不动
        try await bench.run("capture.pin.hideAll")
        table.screens = [table.left]
        bench.events.send(.displaysChanged)
        #expect(!shown.panel.isVisible && [shown, hidden].allSatisfy { table.left.visible.contains($0.panel.frame) })   // 不等恢复就已收回
        try await bench.run("capture.pin.restoreAll")
        for pin in [shown, hidden] { #expect(pin.panel.isVisible && table.left.visible.contains(pin.panel.frame) && pin.panel.zoom == 1) }
        try shown.choose("复制")
        #expect(await eventually { bench.clipboard.image?.width == 200 })
    }
    @Test func 比剩下的屏还大时等比缩到放得下_仍可恢复原尺寸() async throws {
        table.screens = [table.left, PinScreen(id: 2, scale: 1, frame: CGRect(x: 660, y: 0, width: 2000, height: 1200), visible: CGRect(x: 660, y: 0, width: 2000, height: 1200))]
        table.pointer = CGPoint(x: 1500, y: 500)
        let pin = try await table.image(width: 1200, height: 800, scale: 1)
        #expect(pin.panel.zoom == 1 && pin.panel.frame.width == 1200)
        table.screens = [table.left]
        bench.events.send(.displaysChanged)
        #expect(table.left.visible.contains(pin.panel.frame) && abs(pin.panel.zoom - 0.45) < 0.001)
        try pin.choose("原尺寸")
        #expect(pin.panel.zoom == 1 && pin.panel.frame.size == CGSize(width: 1200, height: 800))
    }
    @Test func 长文字限制高度_可滚动_复制仍是全文() async throws {
        let text = (1...200).map { "第 \($0) 行" }.joined(separator: "\n"), pin = try await table.pin(.text(text))
        pin.panel.contentView?.layoutSubtreeIfNeeded()
        let scroll = try #require(pin.panel.contentView?.subviews.first { $0 is PinTextView } as? NSScrollView)
        #expect(table.left.visible.contains(pin.panel.frame) && scroll.documentView!.frame.height > 3000)
        pin.press(119)
        #expect(scroll.documentVisibleRect.maxY >= scroll.documentView!.frame.height - 1)
        pin.press(115)
        #expect(scroll.documentVisibleRect.minY == 0)
        try pin.choose("复制")
        #expect(await eventually { bench.clipboard.writes == [.text] })
        guard case .text(text) = pin.content else { Issue.record("内容变了"); return }
    }

    // MARK: PIN-03

    @Test func 再次编辑拿到当前合成图_编辑停用后菜单里消失_其他照常() async throws {
        var received: [[UInt8]] = []
        Peer.script.perform = { call, _ throws(ActionError) in
            if case .image(let image) = call.input { received.append(TestImage.pixel(try image.cgImage(), 0, 0)) }
            return .empty
        }
        let pin = try await table.image(), text = try await table.pin(.text("字"))
        #expect(pin.titles() == ["复制", "保存…", "再次编辑", "原尺寸", "不透明度", "鼠标穿透", "隐藏全部贴图", "关闭"])
        #expect(!text.titles().contains("再次编辑"))
        let stale = pin.panel.fill()                                  // 菜单打开后编辑器才停用
        try pin.choose("再次编辑")
        #expect(await eventually { received == [[0, 255, 0, 255]] })
        #expect(pin.panel.isVisible && bench.ledger.entries().flatMap(\.holders).allSatisfy { $0.component == "capture.pin" })
        try await bench.runtime.disable(["test.peer"])
        #expect(!pin.titles().contains("再次编辑") && pin.titles().contains("复制"))
        try pin.choose("再次编辑", in: stale)
        #expect(await eventually { pin.panel.notice == "这个功能现在不可用" })
        #expect(received.count == 1)
        try pin.choose("复制")
        #expect(await eventually { bench.clipboard.writes == [.image] })
    }

    // MARK: PIN-04、CAP-01

    @Test func 隐藏全部与恢复全部_菜单按当前状态列出() async throws {
        func listed() -> [ActionID] { bench.router.actions(for: .empty, from: .menu).map(\.id).filter { $0.rawValue.hasPrefix("capture.pin") } }
        #expect(listed() == ["capture.pin.fromClipboard"])
        let first = try await table.image(), second = try await table.pin(.text("字"))
        #expect(listed() == ["capture.pin.fromClipboard", "capture.pin.hideAll", "capture.pin.focus", "capture.pin.closeAll"])
        try first.choose("隐藏全部贴图")
        #expect(table.windows.isEmpty && listed() == ["capture.pin.fromClipboard", "capture.pin.restoreAll", "capture.pin.closeAll"])
        let third = try await table.image()                           // 之后新钉的照常显示
        #expect(table.windows.count == 1 && third.panel.isVisible)
        try await bench.run("capture.pin.restoreAll")
        #expect(first.panel.isVisible && second.panel.isVisible && table.windows.count == 3)
    }
    @Test func 藏着几张就报几张_锁屏藏起的也算_全部显示后不再报() async throws {
        /// 菜单里的那几行。
        func held() -> [Holding] { bench.router.holdings.flatMap { $0.menu ?? [$0] } }
        _ = try await table.image(); _ = try await table.pin(.text("字"))
        #expect(held().isEmpty)
        try await bench.run("capture.pin.hideAll")
        _ = try await table.image()                                  // 之后新钉的没有藏着
        #expect(held() == [Holding(title: "显示隐藏的贴图", symbol: "eye.slash", count: 2, action: "capture.pin.restoreAll")])
        bench.events.send(.locked)
        #expect(held().map(\.count) == [3])
        try await bench.run(try #require(held().first).action)
        #expect(held().isEmpty && table.windows.count == 3)
        // 截屏时的临时隐藏不是用户藏的。
        let lift = bench.curtain.draw()
        #expect(held().isEmpty); lift()
    }
    @Test func 固定按键与组件名称() {
        let manifest = PinComponent.manifest, keys = manifest.actions.filter { $0.scope == .pin && $0.isListed }
        #expect(manifest.title == "贴图" && manifest.symbol == "pin")
        #expect(keys.map(\.title) == ["关闭", "复制"] && keys.map(\.suggestedKey) == [KeyCombo(13, .command), KeyCombo(8, .command)])
        for old in ["图钉", "钉图"] { #expect(Set(CommandSearch.rank(manifest.actions.filter { $0.scope == .global }, query: old).map(\.id)).isSuperset(of: ["capture.pin.pin", "capture.pin.fromClipboard"])) }
        #expect(CommandSearch.rank(manifest.actions, query: "恢复全部贴图").map(\.id) == ["capture.pin.restoreAll"])
    }
    @Test func 截屏临时隐藏期间_手动隐藏_关闭_锁屏都不被收尾覆盖() async throws {
        let kept = try await table.image()
        // 什么都没发生：收尾后原样回来。
        var lift = bench.curtain.draw()
        #expect(!kept.panel.isVisible); lift(); #expect(kept.panel.isVisible)
        // 期间手动隐藏。
        lift = bench.curtain.draw()
        try await bench.run("capture.pin.hideAll")
        lift(); #expect(!kept.panel.isVisible)
        // 期间恢复：等幕布收起才出现。
        lift = bench.curtain.draw()
        try await bench.run("capture.pin.restoreAll")
        #expect(!kept.panel.isVisible); lift(); #expect(kept.panel.isVisible)
        // 期间关闭：不再出现。
        let closed = try await table.image()
        lift = bench.curtain.draw()
        table.component.close(closed)
        lift(); #expect(!closed.panel.isVisible && table.windows.count == 1)
        // 期间锁屏又解锁：仍隐藏，等用户恢复。
        lift = bench.curtain.draw()
        bench.events.send(.locked); lift(); bench.events.send(.unlocked)
        #expect(!kept.panel.isVisible && kept.hiddenByLock && !kept.hidden)
        try await bench.run("capture.pin.restoreAll")
        #expect(kept.panel.isVisible)
    }
    @Test func 两次截屏重叠_都收尾才出现() async throws {
        let pin = try await table.image(), one = bench.curtain.draw(), two = bench.curtain.draw()
        one(); #expect(!pin.panel.isVisible)
        two(); #expect(pin.panel.isVisible)
    }
    @Test func 恢复全部时把够不着的收回屏内() async throws {
        table.screens = [table.left]
        let pin = try await table.image()
        try await bench.run("capture.pin.hideAll")
        pin.panel.setFrameOrigin(CGPoint(x: 5000, y: 5000))
        try await bench.run("capture.pin.restoreAll")
        #expect(pin.panel.isVisible && table.left.visible.contains(pin.panel.frame) && pin.panel.zoom == 1)
    }
    @Test func 有贴图才监听_关掉最后一张全部放手() async throws {
        #expect(bench.events.observerCount == 0)
        let first = try await table.image()
        let second = try await table.pin(.text("字"))
        #expect(bench.events.observerCount == 1)
        table.component.close(first)
        #expect(bench.events.observerCount == 1 && bench.ledger.entries().isEmpty && table.windows == [second.panel])
        try second.choose("关闭")
        #expect(table.isClean)
        bench.events.send(.locked); bench.curtain.draw()()            // 撤掉以后不再有反应
        #expect(table.isClean)
    }
    @Test func 关闭后窗口与图像都不再被任何人留着() async throws {
        final class Weak { weak var panel: PinPanel?; weak var image: ImageRef? }
        let kept = Weak()
        func openAndClose() async throws {
            let pin = try await table.image()
            kept.panel = pin.panel
            if case .image(let image) = pin.content { kept.image = image }
            #expect(pin.press(8, "c", .command))                       // 走真正的菜单，菜单项不能反过来留住窗口
            #expect(await eventually { pin.panel.notice == "已复制" })
            let view = try #require(pin.panel.contentView?.subviews.first { $0 is PinImageView })
            view.displayIfNeeded()
            #expect(view.layer?.contents != nil)
            table.component.close(pin)
            #expect(view.layer?.contents == nil)                      // 图层手里的那份也当场放掉
        }
        try await openAndClose()
        #expect(await eventually { kept.panel == nil && kept.image == nil })
    }
    @Test func 多方共用一张图_各放各的_最后一方才回收() async throws {
        var held: ImageRef?
        Peer.script.perform = { call, _ throws(ActionError) in if case .image(let image) = call.input { held = image }; return .empty }
        Peer.script.shutdown = { () throws(ActionError) in held?.release() }
        let source = try ImageRef(copying: TestImage.make(), scale: 2, owner: bench.ledger.host)
        try await bench.run("peer.edit", from: .intake, input: .image(source))
        let first = try await table.pin(.image(source.transferred(to: bench.ledger.host))), second = try await table.pin(.image(source.transferred(to: bench.ledger.host)))
        func holders() -> [ComponentID] { bench.ledger.entries().flatMap(\.holders).map(\.component).sorted() }
        #expect(bench.ledger.entries().count == 1 && holders() == ["capture.pin", "capture.pin", "host", "test.peer"])   // 一份像素
        source.release()
        table.component.close(first)
        #expect(holders() == ["capture.pin", "test.peer"])
        try second.choose("复制")
        #expect(await eventually { bench.clipboard.image?.width == 200 })
        try await bench.runtime.disable(["test.peer"])
        #expect(holders() == ["capture.pin"])
        bench.answer(.discard)
        try await bench.runtime.disable(["capture.pin"])
        #expect(bench.ledger.entries().isEmpty)
    }

    // MARK: 关闭时还有操作在做

    @Test func 复制后立即关闭_剪贴板仍得到这张图_做完才放手() async throws {
        let board = Board(), gate = Gate(), table = try Table(clipboard: board)
        board.writing = { await gate.wait() }
        let pin = try await table.image()
        #expect(pin.press(8, "c", .command) && pin.press(13, "w", .command))        // 同一瞬间，复制还没轮到执行
        #expect(table.pins.isEmpty && table.windows.isEmpty && table.bench.events.observerCount == 0)
        #expect(await eventually { gate.arrivals == 1 })
        gate.open()
        #expect(await eventually { board.writes.map(\.kind) == [.image] && table.isClean })
        #expect(table.component.notice.text == nil)
    }
    @Test func 选好位置后立即关闭_文件仍写出_失败仍有说明() async throws {
        for error in [nil, ActionError.failed(.diskFull, "空间不足")] {
            let gate = Gate(), pin = try await table.image(), saved = bench.files.saved.count
            bench.files.writing = gate; bench.files.error = error
            try pin.choose("保存…")
            #expect(await eventually { gate.arrivals == 1 })
            table.component.close(pin)
            #expect(table.windows.isEmpty)
            gate.open()
            #expect(await eventually { table.isClean })
            #expect(bench.files.saved.count == saved + (error == nil ? 1 : 0) && table.component.notice.text == (error == nil ? nil : "空间不足"))
        }
        try await bench.runtime.disable(["capture.pin"])
        #expect(table.component.notice.text == nil)
    }
    @Test func 停用时选了保存_写到一半自己关掉这张_仍写完并停用() async throws {
        let pin = try await table.image(), gate = Gate()
        bench.files.writing = gate
        bench.answer(.save)
        let stopping = Task { [bench] () -> ActionError? in do throws(ActionError) { try await bench.runtime.disable(["capture.pin"]); return nil } catch { return error } }
        #expect(await eventually { gate.arrivals == 1 })
        table.component.close(pin)
        gate.open()
        #expect(await stopping.value == nil && bench.files.saved.count == 1 && table.isClean)
    }
    @Test func 停用等在途的复制真正结束_不写剪贴板也不提示() async throws {
        let board = Board(), table = try Table(clipboard: board)
        var ended = false
        board.writing = {
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }
            await Task.detached { try? await Task.sleep(for: .milliseconds(40)) }.value   // 编码停不下来
            ended = true
        }
        let kept = try await table.image(), closed = try await table.image()
        try kept.choose("复制"); try closed.choose("复制")
        table.component.close(closed)
        try await table.bench.runtime.disable(["capture.pin"])
        #expect(ended && board.writes.isEmpty && table.isClean && table.component.notice.text == nil)
    }

    // MARK: 停用

    @Test func 同样大小的几张也分得清_默认文件名不重复() async throws {
        for _ in 0..<3 { try await table.image() }
        #expect(table.component.unsaved.map(\.title) == (1...3).map { "贴图 \($0)（200 × 100）" })
        #expect(table.pins.map(\.panel.title) == (1...3).map { "贴图 \($0)（200 × 100）" })
        bench.answer(.save)
        try await bench.runtime.disable(["capture.pin"])
        let names = bench.files.names
        #expect(names.count == 3 && Set(names).count == 3 && names.allSatisfy { $0.hasPrefix("贴图 ") })
    }
    @Test func 停用前告知未保存数量_取消则全部保持原状() async throws {
        let image = try await table.image(), text = try await table.pin(.text("一段要留着的文字，后面还有"))
        var asked: [String] = []
        bench.runtime.askUnsaved = { asked = $0.map(\.item.title); return nil }
        await #expect(throws: ActionError.cancelled) { try await bench.runtime.disable(["capture.pin"]) }
        #expect(asked == ["贴图 1（200 × 100）", "贴图 2（一段要留着的文字，后面还…）"])
        #expect(bench.runtime.state(of: "capture.pin") == .live && image.panel.isVisible && text.panel.isVisible && bench.events.observerCount == 1)
    }
    @Test func 第二张保存失败_两张都还在_重试只问剩下的() async throws {
        let first = try await table.image(), second = try await table.image()
        var counts: [Int] = [], saves = 0
        bench.runtime.askUnsaved = { items in counts.append(items.count); return Dictionary(uniqueKeysWithValues: items.map { ($0.item.id, .save) }) }
        bench.files.onSave = { saves += 1; bench.files.error = saves == 2 ? .failed(.diskFull, "空间不足") : nil }
        await #expect(throws: ActionError.failed(.diskFull, "空间不足")) { try await bench.runtime.disable(["capture.pin"]) }
        #expect(first.isSaved && !second.isSaved && first.panel.isVisible && second.panel.isVisible)
        #expect(bench.runtime.state(of: "capture.pin") == .live && bench.ledger.entries().count == 2)
        try await bench.runtime.disable(["capture.pin"])
        #expect(counts == [2, 1] && bench.files.saved.count == 2)
        #expect(table.isClean && bench.runtime.state(of: "capture.pin") == .off)
    }
    @Test func 放弃后全部释放_重新启用不带回旧贴图() async throws {
        try await table.image(); try await table.pin(.lines(Self.pair))
        bench.answer(.discard)
        try await bench.runtime.disable(["capture.pin"])
        #expect(table.isClean && bench.files.saved.isEmpty)
        try bench.runtime.enable(["capture.pin"])
        #expect(bench.instance(PinComponent.self) == nil && table.windows.isEmpty)
    }
    @Test func 从菜单保存_只标记不关窗_之后停用不再询问() async throws {
        let image = try await table.image(), text = try await table.pin(.lines(Self.pair))
        try image.choose("保存…")
        #expect(await eventually { image.isSaved })
        #expect(image.panel.isVisible && image.panel.notice == "已保存" && table.component.unsaved.count == 1)
        try text.choose("存为图片…")
        #expect(await eventually { text.isSaved })
        #expect(bench.files.saved.map(\.width).first == 200 && bench.ledger.entries().count == 1)   // 临时画的那张已放掉
        bench.runtime.askUnsaved = { _ in Issue.record("都存过了，不该再问"); return nil }
        try await bench.runtime.disable(["capture.pin"])
        #expect(table.isClean)
    }
    @Test func 保存失败说明原因_取消不提示_都仍算未保存() async throws {
        let pin = try await table.image()
        bench.files.error = .failed(.file, "无法保存到这个位置，请换一个文件夹重试")
        try pin.choose("保存…")
        #expect(await eventually { pin.panel.notice == "无法保存到这个位置，请换一个文件夹重试" })
        let other = try await table.image()
        bench.files.error = .cancelled
        try other.choose("保存…")
        #expect(await eventually { other.panel.level == .floating && other.panel.fill().first { $0.title == "保存…" }?.isEnabled == true })
        #expect(other.panel.notice == nil && table.component.unsaved.count == 2)
    }
    @Test func 保存面板开着_贴图让到普通层级_关闭贴图或停用都收起面板() async throws {
        let pin = try await table.image(), other = try await table.image()
        bench.files.panel = Gate()
        var opened = 0
        bench.files.onSave = { opened += 1 }
        try pin.choose("保存…")
        #expect(await eventually { opened == 1 })
        #expect(pin.panel.level == .normal && other.panel.level == .normal)
        table.component.close(pin)
        #expect(await eventually { other.panel.level == .floating })
        try other.choose("保存…")
        #expect(await eventually { opened == 2 })
        bench.answer(.discard)
        try await bench.runtime.disable(["capture.pin"])              // 面板没有拖成「释放失败」
        #expect(table.isClean && bench.files.saved.isEmpty)
        bench.files.panel?.open()
    }

    // MARK: 键盘与旁白

    @Test func 只用键盘能选中_移动_缩放_切换_关闭_交还() async throws {
        let first = try await table.image(), second = try await table.pin(.text("字"))
        try await bench.run("capture.pin.focus")
        #expect(second.panel.isKeyWindow && !first.panel.isKeyWindow)   // 最上面那张
        second.press(48, "\t")
        #expect(first.panel.isKeyWindow && table.pins.last === first)
        second.press(48, "\t"); first.press(48, "\t", .shift)
        let start = first.panel.frame.origin
        first.press(124); first.press(126, "", .shift)
        #expect(first.panel.frame.origin == CGPoint(x: start.x + 1, y: start.y + 10))
        #expect(first.press(24, "=", .command) && first.panel.zoom == 1.25)
        #expect(first.press(27, "-", .command) && first.panel.zoom == 1)
        #expect(first.press(8, "c", .command))
        #expect(await eventually { bench.clipboard.writes == [.image] })
        first.press(53, "\u{1b}")                                       // Esc 只交还键盘，不关贴图
        #expect(first.panel.isVisible && !first.panel.isKeyWindow && table.pins.count == 2)
        #expect(first.press(13, "w", .command) && table.pins.count == 1)
    }
    @Test func 方向键推不出屏幕() async throws {
        let pin = try await table.image()
        for _ in 0..<200 { pin.press(123, "", .shift) }
        let seen = table.left.visible.intersection(pin.panel.frame)
        #expect(seen.width >= 40 && seen.width < 60)
    }
    @Test func 鼠标放得太靠外时_方向键仍能移回来() async throws {
        table.screens = [table.left]
        let pin = try await table.image(width: 128, height: 80), area = table.left.visible                  // 64×40 点，与单行文字一样高
        for y in [area.minY - 10, area.maxY - 34] {
            let start = CGPoint(x: 300, y: y), inward: (UInt16, CGFloat) = y < area.midY ? (126, 1) : (125, -1), outward: UInt16 = y < area.midY ? 125 : 126
            pin.panel.setFrameOrigin(start)
            pin.press(outward)
            #expect(pin.panel.frame.origin == start)                                                  // 更靠外的方向仍拦住
            pin.press(123); pin.press(124); pin.press(124)
            #expect(pin.panel.frame.origin == CGPoint(x: 301, y: y))
            for _ in 0..<5 { pin.press(inward.0) }
            #expect(pin.panel.frame.origin.y == y + 5 * inward.1)
        }
        pin.panel.setFrameOrigin(CGPoint(x: 5000, y: 5000))
        pin.press(123)
        #expect(area.contains(pin.panel.frame))                                                       // 完全看不见时直接收回
        table.screens = [table.left, table.right]
        pin.panel.setFrameOrigin(CGPoint(x: area.maxX - 64, y: 200))
        for _ in 0..<64 { pin.press(124) }
        #expect(pin.panel.frame.minX == area.maxX)                                                    // 小贴图也能走到旁边的屏
    }
    @Test func 旁白能读出内容并打开菜单() async throws {
        let image = try await table.image(), text = try await table.pin(.lines(Self.pair))
        let picture = try #require(image.panel.contentView), words = try #require(text.panel.contentView)
        #expect(picture.isAccessibilityElement() && picture.accessibilityRole() == .image && picture.accessibilityLabel() == "贴图 1（200 × 100）")
        #expect(words.accessibilityRole() == .staticText && words.accessibilityValue() as? String == "Token expired.\n令牌已过期。\nRetry later.\n请稍后重试。")
        #expect(picture.menu?.delegate === image.panel && image.panel.accessibilityTitle() == "贴图 1（200 × 100）")
    }
}

/// 只问路由，不建实例，不开窗口。
@MainActor @Suite struct 贴图的外部入口 {
    @Test func 系统服务交来图片与文字能钉_文件要先读成图片() {
        let bench = RouterBench(PinComponent.self), kinds = { (action: ActionID) in Set(Content.Kind.allCases.filter { bench.router.availability(of: action, kind: $0, from: .service) == nil }) }
        #expect(kinds("capture.pin.pin") == [.image, .text])
        for action in PinComponent.manifest.actions where action.id != "capture.pin.pin" { #expect(kinds(action.id).isEmpty, "\(action.id)") }
        #expect(bench.instance(PinComponent.self) == nil)
    }
}
