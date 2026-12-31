import AppKit
import Contracts
import ImageIO
import Look
@testable import Selection
import StillCapture
import Testing
import ToolkitTestSupport

/// 都要真的显示窗口、争用键盘焦点，所以逐个跑。
@MainActor @Suite(.serialized) struct 选区 {
    // MARK: 框选与导出

    /// 同一份 200×100 像素样本，分别当作 1 倍屏与 2 倍屏的画面，用鼠标框出同一块像素。
    @Test(arguments: [1, 2] as [CGFloat]) func 两种缩放下框选同一像素样本_导出边缘一致(scale: CGFloat) async throws {
        let desk = Desk([Desk.screen(scale: scale)])
        let session = try await desk.begin()
        session.stage.drag(4, 6, to: 104, 56)
        #expect(session.region == rect(4, 6, 100, 50))
        async let confirmed = session.confirmed()
        session.stage.press(.enter)
        #expect(try await confirmed == .region(rect(4, 6, 100, 50), on: desk.screens[0].display))

        let image = try await session.image()
        // 编码后再解码，核对的是真正导出的 PNG。
        let source = try #require(CGImageSourceCreateWithData(try image.pngData() as CFData, nil))
        let png = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(png.width == 100 && png.height == 50 && image.scale == scale)
        // 样本左上 10×10 为绿，x=100 处红蓝相接：裁剪后绿块剩 6×4，蓝色从第 96 列开始。
        let green: [UInt8] = [0, 255, 0, 255], red: [UInt8] = [255, 0, 0, 255], blue: [UInt8] = [0, 0, 255, 255]
        #expect(TestImage.pixel(png, 5, 3) == green && TestImage.pixel(png, 6, 3) == red && TestImage.pixel(png, 5, 4) == red)
        #expect(TestImage.pixel(png, 95, 49) == red && TestImage.pixel(png, 96, 49) == blue && TestImage.pixel(png, 99, 0) == blue)
        #expect(desk.capture.now.captured == [.display(desk.screens[0].display)])   // 全程只采一次

        image.release(); session.close()
        #expect(desk.isClean)
    }

    @Test func 拖边_移动_误点与重画() async throws {
        let desk = Desk(), session = try await desk.begin(), stage = session.stage
        var changes = 0
        let watch = session.changes.observe { changes += 1 }
        defer { watch.cancel(); session.close() }
        stage.drag(40, 20, to: 120, 60, release: false)
        #expect(session.target == nil && changes == 0 && stage.view.scene.selection == rect(40, 20, 80, 40))   // 没松手不算选定
        stage.mouse(.leftMouseUp, 120, 60)
        #expect(changes == 1)
        stage.drag(120, 40, to: 150, 48)            // 右边
        #expect(session.region == rect(40, 20, 110, 40))
        stage.drag(40, 20, to: 30, 10)              // 左上角
        #expect(session.region == rect(30, 10, 120, 50))
        stage.drag(90, 35, to: 95, 45)              // 内部：整体移动
        #expect(session.region == rect(35, 20, 120, 50))
        stage.click(180, 90)                        // 选区外误点不清掉
        #expect(session.region == rect(35, 20, 120, 50))
        stage.drag(170, 80, to: 190, 95)            // 选区外拖动：重画
        #expect(session.region == rect(170, 80, 20, 15) && changes == 1)
    }

    @Test func 拖过屏幕边界时停在边缘并提示_不带入另一块屏() async throws {
        let desk = Desk([Desk.screen(1), Desk.screen(2, scale: 1, at: CGPoint(x: 160, y: 60))])
        let session = try await desk.begin(), first = session.stages[0], second = session.stages[1]
        #expect(desk.ledger.entries().count == 2)
        first.drag(100, 40, to: 260, 90, release: false)
        #expect(first.view.scene.selection == rect(100, 40, 100, 50) && first.view.scene.hint == ActiveSelection.Hint.oneScreen.text)
        first.mouse(.leftMouseUp, 260, 90)
        #expect(session.target == .region(rect(100, 40, 100, 50), on: desk.screens[0].display))
        #expect(first.view.scene.hint == nil)
        #expect(desk.ledger.entries().count == 1 && second.view.picture == nil)   // 另一块屏的画面已归还
        second.drag(10, 10, to: 60, 60)
        #expect(session.region == rect(100, 40, 100, 50) && second.view.scene.hint == ActiveSelection.Hint.oneScreen.text)
        // 同一句话换到另一块屏要再念一次，留在原处则不重复。
        for _ in 0..<10 { first.press(.left, .shift) }
        second.drag(10, 10, to: 60, 60)
        #expect(session.region == rect(0, 40, 100, 50) && second.view.scene.hint == ActiveSelection.Hint.oneScreen.text)
        let before = desk.said.count
        first.press(.left); first.press(.left)
        #expect(second.view.scene.hint == nil && first.view.scene.hint == ActiveSelection.Hint.oneScreen.text)
        #expect(desk.said.dropFirst(before) == [ActiveSelection.Hint.oneScreen.text.spoken])
        session.close()
        #expect(desk.isClean)
    }

    @Test func 只用键盘完成区域选择() async throws {
        let desk = Desk(), session = try await desk.begin(), stage = session.stage
        defer { session.close() }
        #expect(stage.panel.isKeyWindow)
        stage.press(.enter)                         // 还没选，回车不起作用
        stage.press(.space)
        #expect(session.region == rect(50, 25, 100, 50))
        stage.press(.right); stage.press(.down, .shift)
        #expect(session.region == rect(51, 35, 100, 50))
        #expect(stage.view.scene.loupe == CGPoint(x: 51, y: 35))
        stage.press(.left, .option); stage.press(.up, [.option, .shift])
        #expect(session.region == rect(51, 35, 99, 40))
        for _ in 0..<4 { stage.press(.down, .shift) }
        #expect(session.region == rect(51, 60, 99, 40) && stage.view.scene.hint == ActiveSelection.Hint.edge.text)
        stage.press(.enter)
        #expect(try await session.confirmed() == .region(rect(51, 60, 99, 40), on: desk.screens[0].display))
    }

    @Test func 只用键盘把区域选到另一块屏幕() async throws {
        let desk = Desk([Desk.screen(1), Desk.screen(2, scale: 1, at: CGPoint(x: 200, y: 60))])
        let session = try await desk.begin(), first = session.stages[0], second = session.stages[1]
        defer { session.close() }
        #expect(first.panel.isKeyWindow && first.view.scene.hint == ActiveSelection.Hint.region.text)
        first.press(.tab)
        #expect(second.panel.isKeyWindow && second.view.scene.hint == ActiveSelection.Hint.region.text)
        #expect(first.view.scene.hint == nil && first.view.scene.loupe == nil && session.target == nil)
        second.press(.tab)
        #expect(first.panel.isKeyWindow)
        first.press(.tab, .shift); second.press(.space)
        #expect(session.target == .region(rect(50, 25, 100, 50), on: desk.screens[1].display))
        second.press(.tab)                          // 选定之后别的屏已没有画面
        #expect(second.panel.isKeyWindow && session.region == rect(50, 25, 100, 50))
        second.press(.enter)
        #expect(try await session.confirmed() == .region(rect(50, 25, 100, 50), on: desk.screens[1].display))
    }

    @Test func 指针换到另一块屏时提示与键盘跟过去() async throws {
        let desk = Desk([Desk.screen(1), Desk.screen(2, scale: 1, at: CGPoint(x: 200, y: 60))])
        let session = try await desk.begin(), first = session.stages[0], second = session.stages[1]
        defer { session.close() }
        second.hover(20, 20)
        #expect(second.panel.isKeyWindow && second.view.scene.hint == ActiveSelection.Hint.region.text && first.view.scene.hint == nil)
    }

    /// 点一下另一块屏，系统就把键盘给了那边的面板。不还回来，⌘S 与 Tab 都找不到工具栏。
    @Test(arguments: [SelectionOptions.Mode.region, .window]) func 选定后误点另一块屏_键盘还在选定的那块(_ mode: SelectionOptions.Mode) async throws {
        let desk = Desk([Desk.screen(1), Desk.screen(2, scale: 1, at: CGPoint(x: 200, y: 60))])
        desk.capture.set { $0.windows = [Desk.window(11, rect(60, 20, 80, 60))] }
        let session = try await desk.begin(mode), first = session.stages[0], second = session.stages[1]
        defer { session.close() }
        let bar = NSStackView(views: [NSButton(title: "保存", target: nil, action: nil)])
        session.attach(bar)
        if mode == .region { first.drag(20, 20, to: 120, 80) } else { first.hover(100, 50); first.click(100, 50) }
        let target = try #require(session.target)
        second.panel.makeKey()
        second.click(190, 90)
        #expect(session.target == target && first.panel.isKeyWindow && !second.panel.isKeyWindow)
        first.view.layoutSubtreeIfNeeded(); first.press(.tab)
        #expect(first.panel.firstResponder === bar.arrangedSubviews[0])
    }

    @Test func 松手即确认() async throws {
        let desk = Desk(), session = try await desk.begin(confirmsOnRelease: true)
        session.stage.drag(10, 10, to: 60, 40)
        #expect(try await session.confirmed() == .region(rect(10, 10, 50, 30), on: desk.screens[0].display))
        session.close()

        let only = Desk.window(11, rect(60, 20, 80, 60))
        desk.capture.set { $0.windows = [only] }
        let next = try await desk.begin(.window, confirmsOnRelease: true)
        defer { next.close() }
        next.stage.click(80, 40)
        #expect(try await next.confirmed() == .window(only.window))
    }

    @Test func Esc取消_不产生图像_收场后可以重来() async throws {
        let desk = Desk(), session = try await desk.begin()
        session.stage.drag(10, 10, to: 60, 40)
        session.stage.press(.escape)
        await #expect(throws: ActionError.cancelled) { _ = try await session.confirmed() }
        session.close(); session.close()
        #expect(desk.isClean)
        await #expect(throws: ActionError.cancelled) { _ = try await session.image() }
        try await desk.begin().close()
    }

    /// 调用方正在出图，没有人在等 `confirmed()`。
    @Test func 窗口采集卡住时按Esc_立即收起_之后回车也不出图() async throws {
        let desk = Desk(), gate = Gate(), only = Desk.window(11, rect(60, 20, 80, 60))
        defer { gate.open() }
        desk.capture.set { $0.windows = [only] }
        let session = try await desk.begin(.window), stage = session.stage
        desk.capture.set { $0.gate = gate }
        stage.click(80, 40); stage.press(.enter)
        _ = try await session.confirmed()
        let image = Task { await result { () async throws(ActionError) in try await session.image().release() } }
        #expect(await eventually { gate.arrivals == 1 })
        var changes = 0
        let watch = session.changes.observe { changes += 1 }
        defer { watch.cancel() }
        stage.press(.escape)
        #expect(desk.isClean && session.target == nil && changes == 1)   // 不等调用方，也不等系统
        stage.press(.enter); session.confirm()
        var outcome: Result<Void, ActionError>?
        let waiting = Task { outcome = await image.value }
        #expect(await eventually { outcome != nil })                     // 闸一直没开
        guard case .failure(.cancelled) = outcome else { Issue.record("没有取消：\(String(describing: outcome))"); return }
        await waiting.value
        await #expect(throws: ActionError.cancelled) { _ = try await session.confirmed() }
        gate.open()
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.isClean)
    }

    /// 图已经合成好、还没交出去的时候收场，也不能交出去。
    @Test(arguments: [SelectionOptions.Mode.region, .display, .window]) func 合成途中按Esc或锁屏_不交出图像(_ mode: SelectionOptions.Mode) async throws {
        for isLock in [false, true] {
            let desk = Desk()
            desk.capture.set { $0.windows = [Desk.window(11, rect(0, 0, 200, 100))] }
            let session = try await desk.begin(mode), stage = session.stage
            if mode == .region { stage.drag(10, 10, to: 60, 40) } else { stage.click(80, 40) }
            stage.press(.enter)
            _ = try await session.confirmed()
            let image = Task { await result { () async throws(ActionError) in try await session.image() } }
            // 合成只要几毫秒。每让出一次就看一眼，总能赶在它回到主线程之前。
            func isComposing() -> Bool { desk.ledger.entries().contains { $0.label == "合成截图" } }
            for _ in 0..<100_000 where !isComposing() { await Task.yield() }
            #expect(isComposing())
            if isLock { desk.events.send(.locked) } else { stage.press(.escape) }
            let outcome = await image.value
            #expect(outcome.map { _ in 0 } == .failure(isLock ? .stale : .cancelled) && desk.isClean)
        }
    }

    @Test func 没有人在等时先按Esc再回车_仍是取消() async throws {
        let desk = Desk(), session = try await desk.begin(), stage = session.stage
        stage.drag(10, 10, to: 60, 40)
        stage.press(.escape); stage.press(.enter); session.confirm()
        await #expect(throws: ActionError.cancelled) { _ = try await session.confirmed() }
        await #expect(throws: ActionError.cancelled) { _ = try await session.confirmed() }
        #expect(desk.isClean)
    }

    @Test func 等待确认时取消Task_随即返回() async throws {
        let desk = Desk(), session = try await desk.begin()
        let waiting = Task { await result { () async throws(ActionError) in try await session.confirmed() } }
        await Task.yield()
        waiting.cancel()
        #expect(await waiting.value == .failure(.cancelled))
        session.close()
        #expect(desk.isClean)
    }

    // MARK: 开始之前

    @Test func 没有授权时不倒计时_不采集_不留窗口() async throws {
        let desk = Desk()
        desk.capture.set { $0.accessError = .needsPermission(.screenCapture) }
        let service = desk.center.service(for: desk.owner)
        await #expect(throws: ActionError.needsPermission(.screenCapture)) { _ = try await service.begin(SelectionOptions(mode: .region, delay: .three)) }
        #expect(desk.isClean && desk.ticks.isEmpty && desk.capture.now.captured.isEmpty)
        // 采集途中才发现授权被撤，同样收干净。
        desk.capture.set { $0.accessError = nil; $0.error = .needsPermission(.screenCapture) }
        await #expect(throws: ActionError.needsPermission(.screenCapture)) { _ = try await desk.begin() }
        #expect(desk.isClean)
    }

    @Test func 已有选区或实时会话时报占用_不打断原来的() async throws {
        let desk = Desk(), session = try await desk.begin()
        await #expect(throws: ActionError.busy("test.shot", nil)) { _ = try await desk.begin() }
        #expect(session.stage.panel.isVisible)
        session.close()
        desk.live = .busy("record.video", nil)
        await #expect(throws: ActionError.busy("record.video", nil)) { _ = try await desk.begin() }
        #expect(desk.isClean && desk.capture.now.captured.count == 1)
    }

    enum Interruption: CaseIterable { case button, escape, task, displayGone, locked, sleep, disabled }
    @Test(arguments: Interruption.allCases) func 倒计时中断_不采集_不留窗口(_ how: Interruption) async throws {
        let desk = Desk([Desk.screen(1), Desk.screen(2, at: CGPoint(x: 200, y: 60))])
        let service = desk.center.service(for: desk.owner)
        let task = Task { await result { () async throws(ActionError) in _ = try await service.begin(SelectionOptions(mode: .region, delay: .three)) } }
        #expect(await eventually { desk.ticks.count == 1 })
        desk.ticks[0].gate.open()
        #expect(await eventually { desk.ticks.count == 2 })
        let panel = try #require(desk.countdown)
        await #expect(throws: ActionError.busy("test.shot", nil)) { _ = try await desk.begin() }   // 倒计时也算占用
        let expected: ActionError
        switch how {
        case .button:
            // 不用 performClick：它要跑一段事件循环，测试进程没有在跑的应用，会直接退出。
            let button = panel.contentView!.descendants(NSButton.self)[0]
            #expect(button.cell?.accessibilityLabel() == "取消截图" && button.sendAction(button.action, to: button.target))
            expected = .cancelled
        case .escape: panel.press(.escape); expected = .cancelled
        case .task: task.cancel(); expected = .cancelled
        case .displayGone: desk.screens.removeLast(); desk.events.send(.displaysChanged); expected = .stale
        case .locked: desk.events.send(.locked); expected = .stale
        case .sleep: desk.events.send(.willSleep); expected = .stale
        case .disabled: desk.owner.revoke(); desk.ticks[1].gate.open(); expected = .disabled("test.shot")
        }
        guard case .failure(let error) = await task.value else { Issue.record("没有中断"); return }
        #expect(error == expected && desk.capture.now.captured.isEmpty && desk.isClean)
        desk.ticks.forEach { $0.gate.open() }
        if how != .disabled { try await desk.begin().close() }   // 占用已让出，可以重来
    }

    @Test(arguments: [SelectionOptions.Delay.three, .five]) func 倒计时走完才冻结_采集时小窗已收起(_ delay: SelectionOptions.Delay) async throws {
        let desk = Desk()
        var visible: [Int] = []
        desk.capture.set { $0.onCapture = { visible.append(desk.panels.count) } }
        let task = Task { try await desk.begin(delay: delay) }
        var texts: [String] = []
        for index in 0...delay.rawValue {
            #expect(await eventually { desk.ticks.count == index + 1 } && desk.capture.now.captured.isEmpty)
            if let panel = desk.countdown { texts.append(panel.contentView!.descendants(NSTextField.self)[0].stringValue) }
            desk.ticks[index].gate.open()
        }
        let session = try await task.value
        #expect(texts == (1...delay.rawValue).reversed().map(String.init) && visible == [0])
        #expect(desk.ticks.map(\.length).reduce(.zero, +) == .seconds(delay.rawValue))
        session.close()
        #expect(desk.isClean)
    }

    @Test func 倒计时的旁白首次念整句_之后只念数字_圆环随秒数变短() throws {
        _ = NSApplication.shared
        let panel = CountdownPanel(on: CGRect(x: 0, y: 0, width: 1200, height: 800)) {}
        defer { panel.close() }
        var said: [String] = []
        panel.announce = { said.append($0) }
        let number = try #require(panel.contentView?.descendants(NSTextField.self).first)
        let ring = try #require(number.superview?.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first { $0.strokeColor == NSColor.brandYellow.cgColor })
        for left in [3, 2, 1] {
            panel.show(left)
            #expect(abs(ring.strokeEnd - CGFloat(left) / 3) < 0.001)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                #expect(abs(try #require((ring.animation(forKey: "rest") as? CABasicAnimation)?.toValue as? CGFloat) - CGFloat(left - 1) / 3) < 0.001)
            }
        }
        #expect(said == ["3 秒后截图", "2", "1"])
        let plate = try #require(panel.contentView?.subviews.first)
        #expect(plate.frame.size == CGSize(width: 102, height: 56) && abs(panel.frame.midX - 600) <= 0.5)
    }

    @Test func 系统采集卡住时仍能取消_迟到的画面丢弃() async throws {
        let desk = Desk(), gate = Gate()
        desk.capture.set { $0.gate = gate }
        let task = Task { await result { () async throws(ActionError) in _ = try await desk.center.service(for: desk.owner).begin(SelectionOptions(mode: .region)) } }
        #expect(await eventually { gate.arrivals == 1 })
        task.cancel()
        guard case .failure(.cancelled) = await task.value else { Issue.record("没有取消"); return }
        #expect(desk.isClean)
        gate.open()
        for _ in 0..<20 { await Task.yield() }
        #expect(desk.isClean)
    }

    @Test func 冻结途中锁屏或停用_不出现选区() async throws {
        for isLock in [true, false] {
            let desk = Desk(), gate = Gate()
            desk.capture.set { $0.gate = gate }
            let task = Task { await result { () async throws(ActionError) in _ = try await desk.center.service(for: desk.owner).begin(SelectionOptions(mode: .region)) } }
            #expect(await eventually { gate.arrivals == 1 })
            if isLock { desk.events.send(.locked) } else { desk.owner.revoke() }
            gate.open()
            guard case .failure(let error) = await task.value else { Issue.record("没有中断"); return }
            #expect(error == (isLock ? .stale : .disabled("test.shot")) && desk.isClean)
        }
    }

    @Test func 冻结前后换了分辨率_不拿旧坐标裁新画面() async throws {
        let desk = Desk()
        desk.capture.set { $0.displayFrame = CapturedFrame(image: TestImage.make(width: 100, height: 50), scale: 1) }
        await #expect(throws: ActionError.stale) { _ = try await desk.begin() }
        #expect(desk.isClean)
    }

    // MARK: 窗口与全屏

    @Test func 窗口模式命中最上面那扇_只采它_且只采一次() async throws {
        let desk = Desk(), top = Desk.window(11, rect(60, 20, 80, 60)), under = Desk.window(12, rect(20, 10, 100, 60))
        let shot = CapturedFrame(image: TestImage.make(width: 80, height: 60), scale: 2)
        desk.capture.set { $0.windows = [top, under]; $0.windowFrames[11] = shot }
        let session = try await desk.begin(.window), stage = session.stage
        stage.hover(80, 40)                         // 两扇重叠处
        #expect(stage.view.scene.outline == top.frame && session.target == nil)
        stage.hover(30, 40)
        #expect(stage.view.scene.outline == under.frame)
        stage.click(80, 40)
        #expect(session.target == .window(top.window) && stage.view.scene.selection == top.frame)
        stage.hover(30, 40); stage.press(.enter)    // 点定后指针路过别的窗口，回车确认的仍是点定的那扇
        #expect(try await session.confirmed() == .window(top.window))
        for _ in 0..<2 {                            // 复制失败后重试，用的还是同一帧
            let image = try await session.image(), pixels = try image.cgImage()
            #expect(image.width == 80 && image.height == 60 && TestImage.pixel(pixels, 39, 59) == [255, 0, 0, 255] && TestImage.pixel(pixels, 40, 59) == [0, 0, 255, 255])
            image.release()
        }
        #expect(desk.capture.now.captured == [.display(desk.screens[0].display), .window(top.window)])
        session.close()
        #expect(desk.isClean)
    }

    @Test func 目标窗口关闭回到选择_不改用别的窗口() async throws {
        let desk = Desk(), top = Desk.window(11, rect(60, 20, 80, 60)), under = Desk.window(12, rect(20, 10, 160, 80))
        desk.capture.set { $0.windows = [top, under] }
        let session = try await desk.begin(.window), stage = session.stage
        var changes = 0
        let watch = session.changes.observe { changes += 1 }
        defer { watch.cancel() }
        let confirmed = Task { try await session.confirmed() }
        stage.click(80, 40)
        #expect(session.target == .window(top.window) && changes == 1)
        desk.closed = [11]
        #expect(await eventually { session.target == nil })
        #expect(changes == 2 && stage.view.scene.selection == nil && stage.view.scene.hint == ActiveSelection.Hint.windowClosed.text && stage.panel.isVisible)
        session.confirm()                           // 没有目标，不起作用，也没有悄悄换成下面那扇
        await #expect(throws: ActionError.stale) { _ = try await session.image() }
        stage.click(80, 40); stage.press(.enter)    // 用户自己再选
        #expect(try await confirmed.value == .window(under.window))
        session.close()
        #expect(desk.isClean)
    }

    @Test func 点定后采集才发现窗口没了_抛失效并回到选择() async throws {
        let desk = Desk(), only = Desk.window(11, rect(60, 20, 80, 60))
        desk.capture.set { $0.windows = [only]; $0.closed = [11] }
        let session = try await desk.begin(.window)
        session.stage.click(80, 40)
        #expect(session.target != nil)
        await #expect(throws: ActionError.stale) { _ = try await session.image() }
        #expect(session.target == nil && session.stage.view.scene.hint == ActiveSelection.Hint.windowClosed.text)
        session.close()
        #expect(desk.isClean)
    }

    @Test(arguments: [false, true]) func 采集卡住时窗口关闭或改选_正在等的出图随即报失效(picksAnother: Bool) async throws {
        let desk = Desk(), gate = Gate(), first = Desk.window(11, rect(0, 0, 80, 60)), second = Desk.window(12, rect(100, 0, 80, 60))
        defer { gate.open() }
        desk.capture.set { $0.windows = [first, second] }
        let session = try await desk.begin(.window)
        defer { session.close() }
        desk.capture.set { $0.gate = gate }
        session.stage.click(40, 30)
        var outcome: Result<Void, ActionError>?
        Task { outcome = await result { () async throws(ActionError) in try await session.image().release() } }
        #expect(await eventually { gate.arrivals == 1 })
        if picksAnother { session.stage.click(140, 30) } else { desk.closed = [11] }
        #expect(await eventually { outcome != nil })   // 闸一直没开
        guard case .failure(.stale) = outcome else { Issue.record("\(String(describing: outcome))"); return }
        #expect(session.target == (picksAnother ? .window(second.window) : nil))
    }

    @Test func 窗口采集失败可以重试() async throws {
        let desk = Desk(), only = Desk.window(11, rect(60, 20, 80, 60))
        desk.capture.set { $0.windows = [only] }
        let session = try await desk.begin(.window)
        desk.capture.set { $0.error = .failed(.capture, "未能截取屏幕") }
        session.stage.click(80, 40)
        await #expect(throws: ActionError.failed(.capture, "未能截取屏幕")) { _ = try await session.image() }
        desk.capture.set { $0.error = nil }
        #expect(session.target == .window(only.window))
        try await session.image().release()
        desk.closed = [11]                          // 重试之后仍在留意窗口是否关闭
        #expect(await eventually { session.target == nil })
        session.close()
        #expect(desk.isClean)
    }

    @Test func 窗口采集失败后没有重试_窗口关闭仍会回到选择() async throws {
        let desk = Desk(), only = Desk.window(11, rect(60, 20, 80, 60))
        desk.capture.set { $0.windows = [only] }
        let session = try await desk.begin(.window)
        defer { session.close() }
        desk.capture.set { $0.error = .failed(.capture, "未能截取屏幕") }
        session.stage.click(80, 40)
        await #expect(throws: ActionError.failed(.capture, "未能截取屏幕")) { _ = try await session.image() }
        #expect(session.target == .window(only.window))
        desk.closed = [11]
        #expect(await eventually { session.target == nil })
        #expect(session.stage.view.scene.selection == nil && session.stage.view.scene.hint == ActiveSelection.Hint.windowClosed.text)
    }

    /// 点定 A 之后改选 B，而 B 已经关闭：既不能确认 A，也不能留着 A 等下一次回车。
    @Test(arguments: [false, true]) func 改选的窗口已关闭_不确认先前那扇(confirmsOnRelease: Bool) async throws {
        let desk = Desk(), first = Desk.window(11, rect(0, 0, 80, 60)), second = Desk.window(12, rect(100, 0, 80, 60))
        desk.capture.set { $0.windows = [first, second] }
        let session = try await desk.begin(.window, confirmsOnRelease: confirmsOnRelease), stage = session.stage
        defer { session.close() }
        stage.click(40, 30)
        if confirmsOnRelease { #expect(try await session.confirmed() == .window(first.window)) }
        #expect(session.target == .window(first.window))
        if confirmsOnRelease {
            desk.closed = [12]
            stage.click(140, 30)
        } else {
            stage.press(.right)
            #expect(stage.view.scene.outline == second.frame)
            desk.closed = [12]
            stage.press(.enter)
        }
        #expect(session.target == nil && stage.view.scene.hint == ActiveSelection.Hint.windowClosed.text)
        var confirmed: ScreenTarget?
        let waiting = Task { confirmed = try await session.confirmed() }
        for _ in 0..<20 { await Task.yield() }
        #expect(confirmed == nil)
        stage.click(40, 30); stage.press(.enter)    // 用户自己再选回来
        try await waiting.value
        #expect(confirmed == .window(first.window))
    }

    @Test func 确认之后又改选_先前的确认作废() async throws {
        let desk = Desk(), first = Desk.window(11, rect(0, 0, 80, 60)), second = Desk.window(12, rect(100, 0, 80, 60))
        desk.capture.set { $0.windows = [first, second] }
        let session = try await desk.begin(.window), stage = session.stage
        defer { session.close() }
        stage.click(40, 30); stage.press(.enter)    // 此时没有人在等
        stage.click(140, 30)
        var confirmed: ScreenTarget?
        let waiting = Task { confirmed = try await session.confirmed() }
        for _ in 0..<20 { await Task.yield() }
        #expect(confirmed == nil)
        stage.press(.enter)
        try await waiting.value
        #expect(confirmed == .window(second.window))
    }

    @Test func 在changes回调里收场_不再采集_不留轮询() async throws {
        let desk = Desk(), only = Desk.window(11, rect(60, 20, 80, 60))
        desk.capture.set { $0.windows = [only] }
        var session: ActiveSelection? = try await desk.begin(.window)
        let stage = try #require(session?.stage)
        let watch = session?.changes.observe { [weak session] in session?.close() }
        stage.click(80, 40)
        #expect(desk.isClean)
        try await Task.sleep(for: .milliseconds(30))
        let checks = desk.checks
        #expect(desk.isClean && desk.capture.now.captured == [.display(desk.screens[0].display)])
        watch?.cancel(); session = nil
        try await Task.sleep(for: .milliseconds(50))   // 检查间隔是 5 毫秒
        #expect(desk.checks == checks)
    }

    @Test func 会话没有收场就被丢弃_窗口检查也会停() async throws {
        let desk = Desk(), only = Desk.window(11, rect(60, 20, 80, 60))
        desk.capture.set { $0.windows = [only] }
        var session: ActiveSelection? = try await desk.begin(.window)
        let panel = try #require(session?.stage.panel)
        defer { panel.dismiss() }
        session?.stage.click(80, 40)
        try await session?.image().release()
        weak let gone = session
        session = nil
        #expect(await eventually { gone == nil })
        try await Task.sleep(for: .milliseconds(20))
        let checks = desk.checks
        try await Task.sleep(for: .milliseconds(50))
        #expect(desk.checks == checks)
    }

    @Test func 只用键盘选窗口() async throws {
        let desk = Desk(), windows = [Desk.window(11, rect(60, 20, 80, 60)), Desk.window(12, rect(20, 10, 160, 80)), Desk.window(13, rect(0, 0, 20, 20))]
        desk.capture.set { $0.windows = windows }
        desk.pointer = .zero                        // 指针不在任何窗口上
        let session = try await desk.begin(.window), stage = session.stage
        defer { session.close() }
        stage.press(.right)
        #expect(stage.view.scene.outline == windows[0].frame)
        stage.press(.down); stage.press(.right); stage.press(.right); stage.press(.left)
        #expect(stage.view.scene.outline == windows[2].frame)
        stage.press(.left); stage.press(.enter)     // 高亮后直接回车：选定并确认
        #expect(try await session.confirmed() == .window(windows[1].window))
    }

    @Test func 全屏默认取指针所在屏_可改选() async throws {
        let desk = Desk([Desk.screen(1), Desk.screen(2, scale: 1, at: CGPoint(x: 200, y: 60))])
        desk.pointer = CGPoint(x: 250, y: 100)
        let session = try await desk.begin(.display), displays = desk.screens.map(\.display)
        var changes = 0
        let watch = session.changes.observe { changes += 1 }
        defer { watch.cancel() }
        #expect(session.target == .display(displays[1]))
        session.stages[0].click(10, 10)
        #expect(session.target == .display(displays[0]) && changes == 1)
        session.stages[0].press(.right)
        #expect(session.target == .display(displays[1]) && changes == 2)
        session.stages[1].press(.enter)
        #expect(try await session.confirmed() == .display(displays[1]))
        let image = try await session.image()
        #expect(image.width == 200 && image.height == 100 && image.scale == 1)
        image.release(); session.close()
        #expect(desk.isClean)
    }

    @Test func 全屏模式每块屏都有名称牌_没选中的能用按钮改选() async throws {
        let desk = Desk([Desk.screen(901, width: 1200, height: 800), Desk.screen(902, scale: 1, width: 600, height: 400, at: CGPoint(x: 700, y: 60))])
        let session = try await desk.begin(.display), first = session.stages[0], second = session.stages[1]
        defer { session.close() }
        let bar = bar(["复制"])
        session.attach(bar)
        for stage in session.stages { stage.view.layoutSubtreeIfNeeded() }
        func button(_ stage: Stage) -> SwitchButton? { stage.view.subviews.lazy.compactMap { $0 as? SwitchButton }.first { !$0.isHidden } }
        let plate = try #require(bar.superview as? ToolbarContainer), name = try #require(badge(Words(main: "1200 × 800"), in: first.view))
        #expect(name.frame.minY == 16 && abs(name.frame.midX - 300) <= 0.5)
        #expect(plate.frame.maxY == 400 - 18 && abs(plate.frame.midX - 300) <= 0.5)
        #expect(button(first) == nil && badge(Words(main: "600 × 400"), in: second.view) != nil)
        #expect(session.stages.allSatisfy { $0.view.scene.hint == nil } && desk.said == ["方向键换屏，回车确认，Esc 取消"])
        let other = try #require(button(second))
        #expect(other.words.main == "改截这块" && other.accessibilityRole() == .button && other.accessibilityLabel() == "改截这块")
        #expect(session.notify("话"))                // 顶部已有名称牌
        first.view.layoutSubtreeIfNeeded()
        #expect(badge(Words(main: "话"), in: first.view)?.frame.intersects(name.frame) == false)

        second.click(other.frame.midX, other.frame.midY)
        #expect(session.target == .display(second.screen.display))
        for stage in session.stages { stage.view.layoutSubtreeIfNeeded() }
        #expect(button(second) == nil && plate.superview === second.view)
        #expect(try #require(button(first)).accessibilityPerformPress())   // 旁白按它
        #expect(session.target == .display(first.screen.display))
    }

    @Test func 单屏没有改截这块() async throws {
        let desk = Desk(), session = try await desk.begin(.display), view = session.stage.view
        defer { session.close() }
        view.layoutSubtreeIfNeeded()
        #expect(session.target != nil && view.subviews.compactMap { $0 as? SwitchButton }.allSatisfy(\.isHidden))
        #expect(desk.said == ["回车确认，Esc 取消"])
    }

    @Test func 窗口的名称牌写应用名与尺寸_点定后移到上方() async throws {
        let desk = Desk([Desk.screen(width: 1200, height: 800)])
        let mine = WindowCandidate(window: .init(number: 11, processID: ProcessInfo.processInfo.processIdentifier), frame: rect(200, 200, 600, 300))
        desk.capture.set { $0.windows = [mine] }
        let session = try await desk.begin(.window), stage = session.stage
        defer { session.close() }
        let words = NSRunningApplication.current.localizedName.map { Words(main: $0, detail: "600 × 300") } ?? Words(main: "600 × 300")
        stage.hover(300, 300); stage.view.layoutSubtreeIfNeeded()
        #expect(try #require(badge(words, in: stage.view)).frame.minY == 250 + 16)
        stage.click(300, 300); stage.view.layoutSubtreeIfNeeded()
        #expect(try #require(badge(words, in: stage.view)).frame.maxY == 100 - 16)
        #expect(stage.view.accessibilityValue() as? String == "已选定窗口，600 × 300 像素")
    }

    // MARK: 中断

    @Test func 断屏_锁屏_休眠结束本次选区_之后一直报失效() async throws {
        for event in [SystemEvent.displaysChanged, .locked, .willSleep] {
            let desk = Desk(), session = try await desk.begin()
            session.stage.drag(10, 10, to: 60, 40)
            let waiting = Task { await result { () async throws(ActionError) in try await session.confirmed() } }
            await Task.yield()
            if event == .displaysChanged { desk.screens = [Desk.screen(9)] }
            desk.events.send(event)
            #expect(session.target == nil && desk.isClean)   // 不等组件调用 close()
            #expect(await waiting.value == .failure(.stale))
            await #expect(throws: ActionError.stale) { _ = try await session.confirmed() }
            await #expect(throws: ActionError.stale) { _ = try await session.image() }
            session.close()
        }
    }

    @Test func 选区定下后别的屏幕断开不受影响() async throws {
        let desk = Desk([Desk.screen(1), Desk.screen(2, at: CGPoint(x: 200, y: 60))]), session = try await desk.begin()
        session.stage.drag(10, 10, to: 60, 40)
        desk.screens = [Desk.screen(1, at: CGPoint(x: 90, y: 90))]   // 断开后排列也变了
        desk.events.send(.displaysChanged)
        #expect(session.region == rect(10, 10, 50, 30) && desk.panels.count == 1 && session.stage.panel.frame.origin == CGPoint(x: 90, y: 90))
        session.stepAside()()
        #expect(desk.panels.count == 1)             // 恢复显示时不会把断开那块的窗口带回来
        session.close()
        #expect(desk.isClean)
    }

    @Test func 停用后选区服务与会话都不可用() async throws {
        let desk = Desk(), session = try await desk.begin()
        session.stage.drag(10, 10, to: 60, 40)
        desk.owner.revoke()
        await #expect(throws: ActionError.disabled("test.shot")) { _ = try await session.confirmed() }
        await #expect(throws: ActionError.disabled("test.shot")) { _ = try await session.image() }
        session.close()
        await #expect(throws: ActionError.disabled("test.shot")) { _ = try await desk.begin() }
        #expect(desk.isClean)
    }

    // MARK: 临时隐藏浮窗（CAP-01、A29）

    /// 照第 3 节的公式写的浮窗：可见 = 用户想显示 且 幕布未拉上。
    @MainActor final class Float {
        let window = NSWindow(contentRect: CGRect(x: 300, y: 60, width: 30, height: 30), styleMask: .borderless, backing: .buffered, defer: false)
        var isWanted = true { didSet { refresh() } }
        private let curtain: Curtain, watch = Mutable()
        final class Mutable { var token: Subscription? }
        init(_ curtain: Curtain) {
            self.curtain = curtain
            window.isReleasedWhenClosed = false
            watch.token = curtain.changes.observe { [weak self] in self?.refresh() }
            refresh()
        }
        func refresh() { if isWanted && !curtain.isDrawn { window.orderFrontRegardless() } else { window.orderOut(nil) } }
    }
    enum Ending: CaseIterable { case success, failure, cancel, hiddenMeanwhile }
    @Test(arguments: Ending.allCases) func 强制隐藏浮窗_成功_失败_取消后都回到该有的可见状态(_ ending: Ending) async throws {
        let desk = Desk(), float = Float(desk.curtain)
        defer { float.window.close() }
        var seen: [Bool] = []
        desk.capture.set { $0.canExclude = false; $0.onCapture = { seen.append(float.window.isVisible) } }
        #expect(float.window.isVisible)
        switch ending {
        case .success, .hiddenMeanwhile:
            let session = try await desk.begin()
            #expect(!float.window.isVisible)
            if ending == .hiddenMeanwhile { float.isWanted = false }   // 期间被用户隐藏，不得自行重现
            session.stage.drag(10, 10, to: 60, 40)
            try await session.image().release()
            session.close()
        case .failure:
            desk.capture.set { $0.error = .failed(.capture, "未能截取屏幕") }
            await #expect(throws: ActionError.self) { _ = try await desk.begin() }
        case .cancel:
            let gate = Gate()
            desk.capture.set { $0.gate = gate }
            let task = Task { await result { () async throws(ActionError) in _ = try await desk.center.service(for: desk.owner).begin(SelectionOptions(mode: .region)) } }
            #expect(await eventually { gate.arrivals == 1 })
            task.cancel(); _ = await task.value; gate.open()
        }
        #expect(seen == [false] && float.window.isVisible == (ending != .hiddenMeanwhile) && desk.isClean)
    }

    @Test func 拉幕布后等到浮窗真的撤掉才采集_一直撤不掉也不会等下去() async throws {
        let desk = Desk()
        var left: [Int] = []
        desk.capture.set { $0.exclusionMisses = 3; $0.onCapture = { [capture = desk.capture] in left.append(capture.now.exclusionMisses) } }
        try await desk.begin().close()
        #expect(left == [0])
        desk.capture.set { $0.exclusionMisses = 100 }
        try await desk.begin().close()
        #expect(left == [0, 89])                    // 拉幕布前问一次，之后最多十次
    }

    @Test func 过滤器能排除时不动浮窗() async throws {
        let desk = Desk(), float = Float(desk.curtain)
        defer { float.window.close() }
        let session = try await desk.begin()
        #expect(float.window.isVisible)
        session.close()
    }

    // MARK: 工具栏与让开

    func bar(_ titles: [String], _ tapped: @escaping (String) -> Void = { _ in }) -> NSStackView {
        NSStackView(views: titles.map { title in ClosureButton(title) { tapped(title) } })
    }

    @Test func 工具栏选定后才出现_拖动时隐藏_不压选区_尺寸变了重新摆放() async throws {
        let desk = Desk([Desk.screen(width: 1200, height: 800)]), session = try await desk.begin(), stage = session.stage
        defer { session.close() }
        let bar = bar(["复制"])
        session.attach(bar)
        let plate = try #require(bar.superview as? ToolbarContainer)
        func area(_ rect: CGRect) -> CGRect { rect.applying(CGAffineTransform(scaleX: 0.5, y: 0.5)) }
        func check() {
            stage.view.layoutSubtreeIfNeeded()
            #expect(plate.superview === stage.view && !plate.isHidden && plate.frame.width > 30)
            #expect(stage.view.bounds.contains(plate.frame) && !plate.frame.intersects(area(session.region!)), "\(plate.frame)")
        }
        #expect(plate.superview == nil)
        stage.drag(200, 200, to: 700, 500); check()
        #expect(plate.frame.origin == CGPoint(x: 100, y: 250 + 14) && plate.frame.height == 44)
        stage.drag(700, 500, to: 900, 790, release: false)
        stage.view.layoutSubtreeIfNeeded()
        #expect(plate.isHidden)
        stage.mouse(.leftMouseUp, 900, 790); check()          // 下方没位置了，换到上方
        let narrow = plate.frame.width
        for title in ["保存", "钉住"] { bar.addArrangedSubview(ClosureButton(title) {}) }
        check()
        #expect(plate.frame.width > narrow)
        stage.click(plate.frame.midX * 2, (plate.frame.minY + 2) * 2)   // 点在工具栏空隙，不影响选区
        #expect(session.region == rect(200, 200, 700, 590))
    }

    @Test func 内容自带底板时不再垫一层_两条之间的空隙也不会重新框选() async throws {
        let desk = Desk([Desk.screen(width: 1200, height: 800)]), session = try await desk.begin(), stage = session.stage
        defer { session.close() }
        let bars = NSStackView(views: ["复制", "重试"].map { FloatingBar(ClosureButton($0) {}) })
        bars.orientation = .vertical
        bars.spacing = 10
        session.attach(bars)
        stage.drag(200, 200, to: 700, 500)
        stage.view.layoutSubtreeIfNeeded()
        let plate = try #require(bars.superview as? ToolbarContainer)
        #expect(plate.subviews == [bars] && plate.frame.origin == CGPoint(x: 100, y: 264) && plate.frame.height == 98)
        stage.drag(plate.frame.midX * 2, 2 * (264 + 49), to: 900, 700)
        #expect(session.region == rect(200, 200, 500, 300))
        #expect(plate.controls.count == 2)
    }

    @Test func 键盘能走到工具栏按钮_回车与Esc仍有效() async throws {
        let desk = Desk([Desk.screen(width: 1200, height: 800)]), session = try await desk.begin(), stage = session.stage
        defer { session.close() }
        let bar = bar(["复制", "保存", "停用"])
        (bar.arrangedSubviews[2] as? NSButton)?.isEnabled = false
        session.attach(bar)
        stage.press(.space); stage.view.layoutSubtreeIfNeeded()
        stage.press(.tab)
        #expect(stage.panel.firstResponder === bar.arrangedSubviews[0])
        stage.press(.tab)
        #expect(stage.panel.firstResponder === bar.arrangedSubviews[1])   // 按空格触发按钮要有在跑的应用，见 AppTests
        stage.press(.right)                         // 焦点在按钮上时仍能微调
        #expect(session.region == rect(301, 200, 600, 400))
        stage.press(.tab)                           // 跳过不可用的，回到画面
        #expect(stage.panel.firstResponder === stage.view)
        stage.press(.tab, .shift)
        #expect(stage.panel.firstResponder === bar.arrangedSubviews[1])
        stage.press(.enter)
        _ = try await session.confirmed()
        bar.arrangedSubviews[1].removeFromSuperview()   // 使用方撤掉了有焦点的按钮
        stage.press(.left)
        #expect(session.region == rect(300, 200, 600, 400) && stage.panel.firstResponder === stage.view)
        stage.press(.escape)
        await #expect(throws: ActionError.cancelled) { _ = try await session.confirmed() }
    }

    @Test func 让开时全部收起_恢复后原样_收场后恢复无害() async throws {
        let desk = Desk(), session = try await desk.begin()
        session.stage.drag(10, 10, to: 60, 40)
        let back = session.stepAside(), other = session.stepAside()
        #expect(desk.panels.isEmpty && session.region == rect(10, 10, 50, 30) && desk.ledger.entries().count == 1)
        back(); back()
        #expect(desk.panels.isEmpty)                // 还有一处在让开
        other()
        #expect(desk.panels.count == 1)
        let last = session.stepAside()
        desk.events.send(.locked)                   // 让开期间锁屏照常收场
        #expect(desk.isClean)
        last()
        #expect(desk.panels.isEmpty)
        await #expect(throws: ActionError.stale) { _ = try await session.confirmed() }
    }

    // MARK: 使用方的一句话

    @Test func 一句话与选区的提示各占一行_念一次_到时撤下() async throws {
        let desk = Desk([Desk.screen(width: 1200, height: 800)], noticeTime: .milliseconds(150)), session = try await desk.begin(), view = session.stage.view
        defer { session.close() }
        let before = desk.said.count
        view.layoutSubtreeIfNeeded()
        let hint = try #require(badge(ActiveSelection.Hint.region.text, in: view)).frame
        #expect(session.notify("先完成这一次"))
        view.layoutSubtreeIfNeeded()
        let notice = try #require(badge(Words(main: "先完成这一次"), in: view))
        #expect(badge(ActiveSelection.Hint.region.text, in: view)?.frame == hint)               // 原来的提示不动
        #expect(!notice.frame.intersects(hint) && view.bounds.contains(notice.frame))
        #expect(desk.said.dropFirst(before) == ["先完成这一次"] && session.target == nil && session.stage.panel.isKeyWindow)
        #expect(await eventually { view.scene.notice == nil })
        view.layoutSubtreeIfNeeded()
        #expect(badge(Words(main: "先完成这一次"), in: view) == nil && badge(ActiveSelection.Hint.region.text, in: view) != nil && desk.said.count == before + 1)
    }
    /// 看得见的那块提示。
    private func badge(_ words: Words, in view: OverlayView) -> Badge? { view.subviews.lazy.compactMap { $0 as? Badge }.first { !$0.isHidden && $0.words == words } }

    @Test func 连着写两句_只留后一句_从头计时() async throws {
        let desk = Desk(noticeTime: .milliseconds(400)), session = try await desk.begin(), view = session.stage.view
        defer { session.close() }
        #expect(session.notify("第一句"))
        try await Task.sleep(for: .milliseconds(250))
        #expect(session.notify("第二句"))
        try await Task.sleep(for: .milliseconds(250))                                           // 第一句的时间已过
        #expect(view.scene.notice == "第二句")
        #expect(await eventually { view.scene.notice == nil })
    }

    @Test func 窗口已关闭的提示不会被盖住_先后都一样() async throws {
        let desk = Desk([Desk.screen(width: 1200, height: 800)]), first = Desk.window(11, rect(60, 300, 800, 400)), second = Desk.window(12, rect(60, 320, 700, 300))
        desk.capture.set { $0.windows = [first, second] }
        let session = try await desk.begin(.window), stage = session.stage
        defer { session.close() }
        func check(_ line: Int = #line) {
            stage.view.layoutSubtreeIfNeeded()
            let lost = badge(ActiveSelection.Hint.windowClosed.text, in: stage.view), notice = badge(Words(main: "先完成这一次"), in: stage.view)
            #expect(lost != nil && notice != nil && lost?.frame.intersects(notice?.frame ?? .zero) == false, "第 \(line) 行")
        }
        stage.click(80, 340)
        #expect(session.notify("先完成这一次"))                                                  // 先说话，窗口后关
        desk.closed = [11]
        #expect(await eventually { session.target == nil })
        check()
        stage.click(80, 340)
        #expect(session.target != nil && stage.view.scene.notice == nil)                         // 选定目标即撤下
        desk.closed = [11, 12]
        #expect(await eventually { session.target == nil })
        #expect(session.notify("先完成这一次"))                                                  // 窗口先关，再说话
        check()
    }

    @Test func 一句话写在正在看的那块屏_换屏跟过去() async throws {
        let desk = Desk([Desk.screen(1), Desk.screen(2, scale: 1, at: CGPoint(x: 200, y: 60))])
        desk.pointer = CGPoint(x: 210, y: 70)                                                   // 指针在第二块屏
        let session = try await desk.begin(), first = session.stages[0].view, second = session.stages[1].view
        defer { session.close() }
        #expect(session.notify("话") && first.scene.notice == nil && second.scene.notice == "话")
        session.stages[1].press(.tab)
        #expect(first.scene.notice == "话" && second.scene.notice == nil)
        session.stages[1].hover(20, 20)
        #expect(first.scene.notice == nil && second.scene.notice == "话" && desk.said.filter { $0 == "话" }.count == 1)
    }

    /// 指针没动，用户是用方向键走到另一块屏的。
    @Test func 全屏模式用方向键换屏后_一句话写在新选的那块() async throws {
        let desk = Desk([Desk.screen(1), Desk.screen(2, scale: 1, at: CGPoint(x: 200, y: 60))])
        desk.pointer = CGPoint(x: 210, y: 70)                                                   // 指针在第二块屏
        let session = try await desk.begin(.display), first = session.stages[0], second = session.stages[1]
        defer { session.close() }
        second.press(.right)
        try #require(session.target == .display(first.screen.display) && first.panel.isKeyWindow)
        #expect(session.notify("话") && first.view.scene.notice == "话" && second.view.scene.notice == nil)
        first.press(.left)
        #expect(session.notify("又一句") && first.view.scene.notice == nil && second.view.scene.notice == "又一句")
    }

    @Test func 指针所在的屏断开后_一句话移到选区那块() async throws {
        let desk = Desk([Desk.screen(1), Desk.screen(2, scale: 1, at: CGPoint(x: 200, y: 60))]), session = try await desk.begin()
        defer { session.close() }
        let first = session.stages[0], second = session.stages[1]
        first.drag(20, 20, to: 120, 80)
        second.hover(20, 20)
        #expect(session.notify("话") && first.view.scene.notice == nil && second.view.scene.notice == "话")
        desk.screens.removeLast()
        desk.events.send(.displaysChanged)
        #expect(session.target != nil && session.stages.count == 1 && first.view.scene.notice == "话")
    }

    @Test func 让开期间与收场之后不写也不念_恢复后不补() async throws {
        let desk = Desk(), session = try await desk.begin(), back = session.stepAside()
        #expect(!session.notify("话"))
        back()
        #expect(session.stage.view.scene.notice == nil && !desk.said.contains("话"))
        #expect(session.notify("话"))
        session.stage.press(.escape)
        #expect(!session.notify("又一句") && desk.said.filter { $0.contains("话") }.count == 1 && !desk.said.contains("又一句") && desk.isClean)
    }

    // MARK: 区域模式自动圈出窗口与控件

    private static let front = Desk.window(11, rect(60, 20, 80, 60)), back = Desk.window(12, rect(20, 10, 160, 80))
    private func catching() -> Desk {
        let desk = Desk()
        desk.capture.set { $0.windows = [Self.front, Self.back] }
        return desk
    }

    @Test func 指向窗口即圈出_点一下选中_画面取自冻结的那一帧() async throws {
        let desk = catching(), session = try await desk.begin(), stage = session.stage
        defer { session.close() }
        #expect(stage.view.scene.outline == Self.front.frame && stage.view.scene.hint == ActiveSelection.Hint.caught.text)   // 指针一开始就在正中
        #expect(stage.view.scene.label == Words(main: "80 × 60") && session.target == nil)
        stage.hover(30, 50)
        #expect(stage.view.scene.outline == Self.back.frame)
        stage.hover(5, 5)
        #expect(stage.view.scene.outline == nil && stage.view.scene.label == nil)
        stage.click(5, 5)                            // 桌面上点一下仍不算
        #expect(session.target == nil)
        stage.hover(100, 50); stage.click(100, 50)
        #expect(session.region == Self.front.frame && stage.view.scene.outline == nil && stage.view.scene.hint == nil)
        let image = try await session.image()
        image.release()
        #expect(desk.capture.now.captured == [.display(desk.screens[0].display)])   // 没有另采那扇窗口
        // 选中的就是普通选区：能拖边，别处误点不改选。
        stage.drag(140, 50, to: 150, 50)
        #expect(session.region == rect(60, 20, 90, 60))
        stage.click(30, 85)
        #expect(session.region == rect(60, 20, 90, 60))
    }

    @Test func 圈着窗口时照样能拖出任意区域() async throws {
        let desk = catching(), session = try await desk.begin(), stage = session.stage
        defer { session.close() }
        stage.hover(70, 30)
        stage.mouse(.leftMouseDown, 70, 30); stage.mouse(.leftMouseDragged, 71, 31)
        #expect(stage.view.scene.outline == Self.front.frame)     // 手抖还不算拖
        stage.mouse(.leftMouseDragged, 90, 50)
        #expect(stage.view.scene.outline == nil && stage.view.scene.selection == rect(70, 30, 20, 20))
        stage.mouse(.leftMouseUp, 90, 50)
        #expect(session.region == rect(70, 30, 20, 20))
    }

    @Test func 回车选中圈出的并确认() async throws {
        let desk = catching(), session = try await desk.begin()
        defer { session.close() }
        session.stage.press(.enter)
        #expect(try await session.confirmed() == .region(Self.front.frame, on: desk.screens[0].display))
    }

    @Test func 控件优先_滚轮换到外层与里层_挑过之后在里面移动不变() async throws {
        let desk = catching(), button = rect(90, 40, 20, 20), panel = rect(70, 30, 60, 40)
        desk.elements[11] = [button, panel]
        let session = try await desk.begin(), stage = session.stage
        defer { session.close() }
        #expect(await eventually { stage.view.scene.outline == button })
        stage.wheel(-1)
        #expect(stage.view.scene.outline == button)               // 已是最里层
        stage.wheel(1)
        #expect(stage.view.scene.outline == panel)
        let asked = desk.lookups
        stage.hover(75, 35)
        #expect(stage.view.scene.outline == panel && desk.lookups == asked)
        stage.wheel(1); stage.wheel(1)
        #expect(stage.view.scene.outline == Self.front.frame)
        stage.wheel(-1)
        stage.hover(65, 25)                                       // 出了挑中的那块，重新认
        #expect(await eventually { stage.view.scene.outline == Self.front.frame })
        stage.hover(100, 50)
        #expect(await eventually { stage.view.scene.outline == button })
        stage.click(100, 50)
        #expect(session.region == button)
        stage.wheel(1)                                            // 选定之后滚轮不动选区
        #expect(session.region == button)
    }

    @Test func 对方迟迟不答时先认窗口_答案晚到不改已选的() async throws {
        let desk = catching(), gate = Gate()
        defer { gate.open() }
        desk.elements[11] = [rect(90, 40, 20, 20)]
        desk.elementGate = gate
        let session = try await desk.begin(), stage = session.stage
        #expect(await eventually { desk.lookups == 1 })
        stage.hover(101, 51); stage.hover(102, 52)
        #expect(desk.lookups == 1 && stage.view.scene.outline == Self.front.frame)   // 同时只问一个
        stage.click(102, 52)
        gate.open()
        for _ in 0..<20 { await Task.yield() }
        #expect(session.region == Self.front.frame && desk.lookups == 1)
        session.close()
        #expect(desk.isClean)
    }

    @Test func 松手即确认的取字不圈窗口_误点不开工() async throws {
        let desk = catching(), session = try await desk.begin(confirmsOnRelease: true), stage = session.stage
        defer { session.close() }
        stage.hover(100, 50); stage.click(100, 50)
        #expect(stage.view.scene.outline == nil && stage.view.scene.hint == ActiveSelection.Hint.region.text && session.target == nil && desk.lookups == 0)
    }

    @Test func 不移动指针直接点另一块屏_选中那边的窗口() async throws {
        let desk = Desk([Desk.screen(1), Desk.screen(2, scale: 1, at: CGPoint(x: 200, y: 60))])
        desk.capture.set { $0.windows = [Self.front] }            // 假采集对两块屏报同一份
        let session = try await desk.begin(), second = session.stages[1]
        defer { session.close() }
        second.click(100, 50)
        #expect(session.target == .region(Self.front.frame, on: desk.screens[1].display))
        #expect(session.stages[0].view.scene.outline == nil)
    }

    // MARK: 放大镜

    @Test func 放大镜正中就是指针所在像素() throws {
        _ = NSApplication.shared
        let loupe = Loupe()
        loupe.frame.size = Loupe.size
        loupe.picture = TestImage.make()
        /// 以正中那格为原点，第 (x, y) 格的颜色。
        func cell(_ x: Int, _ y: Int) throws -> String {
            let rep = try #require(loupe.bitmapImageRepForCachingDisplay(in: loupe.bounds))
            loupe.cacheDisplay(in: loupe.bounds, to: rep)
            let scale = Double(rep.pixelsWide) / loupe.bounds.width
            let color = try #require(rep.colorAt(x: Int((5.5 + Double(x)) * 12 * scale), y: Int((4.5 + Double(y)) * 12 * scale))?.usingColorSpace(.sRGB))
            let parts = [("红", color.redComponent), ("绿", color.greenComponent), ("蓝", color.blueComponent)].filter { $0.1 > 0.6 }.map(\.0)
            return parts.count == 1 ? parts[0] : "底色"
        }
        loupe.point = CGPoint(x: 9.7, y: 9.2)       // 绿块的右下角那个像素
        #expect(loupe.text == "9, 9")
        #expect(try [cell(0, 0), cell(-1, -1), cell(1, 0), cell(0, 1)] == ["绿", "绿", "红", "红"])
        loupe.point = CGPoint(x: 99, y: 50)         // 红蓝分界左侧
        #expect(loupe.text == "99, 50")
        #expect(try [cell(0, 0), cell(1, 0), cell(-1, 0)] == ["红", "蓝", "红"])
        loupe.point = .zero                         // 屏幕以外不画
        #expect(try [cell(0, 0), cell(-1, 0), cell(0, -1)] == ["绿", "底色", "底色"])
    }

    // MARK: 可访问

    @Test func 提示的原文() {
        let all: [ActiveSelection.Hint] = [.region, .caught, .window, .noWindow, .windowClosed, .oneScreen, .edge, .keys]
        #expect(all.map(\.text) == [
            Words(main: "拖动框选", detail: "Esc 取消"), Words(main: "点按选中 · 拖动框选", detail: "滚轮换大小 · Esc 取消"), Words(main: "点按窗口", detail: "Esc 取消"), Words(main: "没有可截的窗口", detail: "Esc 取消"),
            Words(main: "窗口已关闭", detail: "点按窗口重选"), Words(main: "一次只能选一块屏幕"), Words(main: "已到屏幕边缘"),
            Words(main: "方向键移动 · ⌥ 调整大小 · ⇧ 每次 10 像素")])
    }

    @Test func 选区有名称_说明与随选区更新的值() async throws {
        let desk = Desk(), session = try await desk.begin(), view = session.stage.view
        defer { session.close() }
        #expect(session.stage.panel.title == "截图选区" && view.accessibilityLabel()?.isEmpty == false && view.accessibilityHelp()?.contains("方向键") == true)
        #expect(view.accessibilityValue() as? String == "尚未选定")
        session.stage.drag(10, 20, to: 60, 60)
        #expect(view.accessibilityValue() as? String == "50 × 40 像素，左 10，上 20" && view.scene.label == Words(main: "50 × 40"))
        session.attach(bar(["复制"]))
        let toolbar = try #require(view.subviews.compactMap { $0 as? ToolbarContainer }.first)
        #expect(toolbar.accessibilityRole() == .toolbar && toolbar.accessibilityLabel() == "截图工具栏")
    }
}

private final class ClosureButton: NSButton {
    private var run: () -> Void = {}
    convenience init(_ title: String, _ run: @escaping () -> Void) {
        self.init(title: title, target: nil, action: nil)
        self.run = run
        target = self; action = #selector(tapped)
    }
    @objc private func tapped() { run() }
}
extension NSView {
    func descendants<T: NSView>(_ type: T.Type) -> [T] { subviews.flatMap { ($0 as? T).map { [$0] } ?? $0.descendants(type) } }
}

/// 选区用合成画面，不上屏，不依赖本机程序坞的位置与大小。
@MainActor @Suite(.serialized) struct 程序坞命中 {
    let desk = Desk([Desk.screen(width: 1200, height: 800)], isUnseen: true)

    @Test func 指针进程序坞不穿透到背后窗口_可从底边自由拖框() async throws {
        // 双倍屏，前窗停在程序坞上沿，后窗往下多伸了 44 点。屏幕原点不在主屏。
        let frame = desk.screens[0].frame
        desk.screens[0].visibleFrame = CGRect(x: frame.minX, y: frame.minY + 72, width: 600, height: 295)
        let front = Desk.window(21, rect(0, 66, 1200, 590)), back = Desk.window(22, rect(300, 100, 1000, 644))
        desk.capture.set { $0.windows = [front, back] }
        let session = try await desk.begin(), stage = session.stage
        defer { session.close() }
        stage.hover(600, 655)
        #expect(stage.view.scene.outline == front.frame)
        stage.hover(600, 656)
        #expect(stage.view.scene.outline == nil && stage.view.scene.label == nil)
        stage.wheel(-1)
        stage.view.send(.down(CGPoint(x: 600, y: 710))); stage.view.send(.up)
        #expect(session.target == nil)
        stage.hover(600, 600)
        #expect(stage.view.scene.outline == front.frame)
        stage.view.send(.down(CGPoint(x: 240, y: 790)))
        stage.view.send(.dragged(CGPoint(x: 520, y: 600)))
        stage.view.send(.up)
        #expect(session.region == rect(240, 600, 280, 190))
    }

    @Test func 侧边程序坞和顶部菜单栏不透选_不影响正常窗口命中() async throws {
        let frame = desk.screens[0].frame, window = Desk.window(23, desk.screens[0].limit)
        desk.capture.set { $0.windows = [window] }
        desk.screens[0].visibleFrame = CGRect(x: frame.minX + 60, y: frame.minY, width: 540, height: 370)
        let session = try await desk.begin(.window), stage = session.stage
        defer { session.close() }
        stage.hover(119, 300)
        #expect(stage.view.scene.outline == nil)
        stage.hover(120, 300)
        #expect(stage.view.scene.outline == window.frame)
        stage.hover(700, 59)
        #expect(stage.view.scene.outline == nil)
        stage.hover(700, 60)
        #expect(stage.view.scene.outline == window.frame)
    }
}
