import AppKit
import Contracts
import Look
@testable import Popdo
@testable import Selection
@testable import StillCapture
import Testing

/// 固定画面，不碰真实屏幕。替身库不进 App 目标，这里另写一个最小的。
private struct Still: StillCapture {
    func checkAccess() throws(ActionError) {}
    func canExcludeOwnWindows() async throws(ActionError) -> Bool { true }
    var windows: [WindowCandidate] = []
    func windows(on display: ScreenTarget.Display) async throws(ActionError) -> [WindowCandidate] { windows }
    func capture(_ target: ScreenTarget) async throws(ActionError) -> CapturedFrame {
        let (width, height, scale): (Int, Int, CGFloat)
        switch target {
        case .display(let display): (width, height, scale) = (display.pixelWidth, display.pixelHeight, display.scale)
        case .window(let window):
            guard let size = windows.first(where: { $0.window == window })?.frame.size else { throw .stale }
            (width, height, scale) = (Int(size.width), Int(size.height), 2)
        default: throw .stale
        }
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw .stale }
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return CapturedFrame(image: context.makeImage()!, scale: scale)
    }
}
@MainActor private final class Tapped: NSObject {
    var titles: [String] = [], menuLevel: NSWindow.Level?
    let menu = NSMenu()
    @objc func tap(_ sender: NSButton) { titles.append(sender.title) }
    /// 菜单开着时主线程在它自己的循环里，用定时器看一眼层级再收起。
    @objc func look() {
        menuLevel = NSApp.windows.filter { $0.isVisible && !($0 is OverlayPanel) && String(describing: Swift.type(of: $0)).contains("Menu") }.map(\.level).max()
        menu.cancelTracking()
    }
}
@MainActor @Suite(.serialized, .ownsScreen) struct 选区接入 {
    let ledger = Ledger()
    var overlays: [NSWindow] { NSApp.windows.filter { ($0 is OverlayPanel || $0 is CountdownPanel) && $0.isVisible } }

    /// 能力表里领到的是同一个中心、各自的门面。没有授权时经完整链路得到 `.needsPermission`，不弹窗也不留窗口。
    @Test(.enabled(if: !CGPreflightScreenCaptureAccess())) func 登记后声明了能力即可领取_未授权时如实报告() async throws {
        let app = Composition(shell: RecordingShell(), defaults: .fresh, dataFolder: .temporaryDirectory.appending(path: UUID().uuidString), permissions: NoPermissions())
        let manifest = ComponentManifest(id: "test.shot", title: "截图", enabledByDefault: true, actions: [ActionDescriptor(id: "shot.go", title: "截", requires: [Capability.selection.id])])
        let service = try app.capabilities.context(for: ledger.host, manifest: manifest).service(.selection)
        await #expect(throws: ActionError.needsPermission(.screenCapture)) { () async throws in _ = try await service.begin(SelectionOptions(mode: .region, delay: .five)) }
        #expect(overlays.isEmpty && ledger.entries().isEmpty && !app.curtain.isDrawn && !app.systemEvents.isListening)
    }

    /// 在跑着的应用里走一遍真实的屏幕、事件分发与菜单层级。画面是纯色，几十毫秒就收起。
    @Test func 盖住整块屏幕_键盘可到按钮_按钮弹出的菜单不被压住() async throws {
        let desk = SystemEventMonitor()
        let center = SelectionCenter(capture: Still(), curtain: Curtain(), events: desk)
        let front = NSWorkspace.shared.frontmostApplication
        let session = try #require(try await center.service(for: ledger.host).begin(SelectionOptions(mode: .region)) as? ActiveSelection)
        defer { session.close() }
        #expect(session.stages.count == NSScreen.screens.count && overlays.count == NSScreen.screens.count)
        for stage in session.stages { #expect(NSScreen.screens.contains { $0.frame == stage.panel.frame }) }   // 连菜单栏一起盖住
        let panel = try #require(session.stages.first { $0.panel.isKeyWindow }?.panel)
        #expect(panel.allowsToolTipsWhenApplicationIsInactive)
        #expect(NSWorkspace.shared.frontmostApplication == front)   // 不抢前台，收起后焦点自然回去

        let tapped = Tapped(), bar = NSStackView(views: ["复制", "保存"].map { NSButton(title: $0, target: tapped, action: #selector(Tapped.tap)) })
        session.attach(bar)
        press(49, " ", in: panel)                       // 空格：从中央开始
        #expect(session.target != nil)
        panel.contentView?.layoutSubtreeIfNeeded()
        press(48, "\t", in: panel); press(48, "\t", in: panel)
        #expect(panel.firstResponder === bar.arrangedSubviews[1])
        press(49, " ", in: panel)
        #expect(await eventually { tapped.titles == ["保存"] })
        #expect((bar.superview as? ToolbarContainer)?.focused === bar.arrangedSubviews[1])   // 焦点框跟着走

        tapped.menu.addItem(withTitle: "更多", action: nil, keyEquivalent: "")
        RunLoop.main.add(Timer(timeInterval: 0.1, target: tapped, selector: #selector(Tapped.look), userInfo: nil, repeats: false), forMode: .eventTracking)
        tapped.menu.popUp(positioning: nil, at: CGPoint(x: 20, y: 20), in: panel.contentView)
        #expect(try #require(tapped.menuLevel) >= panel.level)

        press(53, "\u{1b}", in: panel)
        await #expect(throws: ActionError.cancelled) { _ = try await session.confirmed() }
        session.close()
        #expect(overlays.isEmpty && ledger.entries().isEmpty && !desk.isListening)
    }

    /// 名称取自系统，假屏幕没有，只能在真实屏幕上核对。
    @Test func 全屏模式的名称牌写显示器名与尺寸() async throws {
        let center = SelectionCenter(capture: Still(), curtain: Curtain(), events: SystemEventMonitor())
        let session = try #require(try await center.service(for: ledger.host).begin(SelectionOptions(mode: .display)) as? ActiveSelection)
        defer { session.close() }
        for stage in session.stages {
            let screen = try #require(NSScreen.screens.first { $0.frame == stage.panel.frame }), display = stage.screen.display
            #expect(stage.view.scene.label == Words(main: screen.localizedName, detail: "\(display.pixelWidth) × \(display.pixelHeight)"))
        }
    }

    /// Esc 在主循环里单独分发，测试不握着窗口：窗口在处理自己的按键途中收场，不能提前释放。
    @Test func 没有人握着窗口时按Esc_当场收起不崩溃() async throws {
        let center = SelectionCenter(capture: Still(), curtain: Curtain(), events: SystemEventMonitor(), environment: small)
        for _ in 0..<5 {
            let session = try await center.service(for: ledger.host).begin(SelectionOptions(mode: .region))
            defer { session.close() }
            let number = try #require(overlays.first).windowNumber
            RunLoop.main.perform {
                MainActor.assumeIsolated {
                    NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number,
                                                     context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
                }
            }
            try #require(await eventually { overlays.isEmpty })
            #expect(ledger.entries().isEmpty)
            await #expect(throws: ActionError.cancelled) { _ = try await session.confirmed() }
        }
    }

    /// 真的画到屏幕上再读回来：亮着的正是选区，别处都压暗，没有上下颠倒，边框不盖住选区里的像素。
    @Test func 画面上亮着的区域正是选区() async throws {
        let center = SelectionCenter(capture: Still(), curtain: Curtain(), events: SystemEventMonitor(), environment: small)
        let session = try #require(try await center.service(for: ledger.host).begin(SelectionOptions(mode: .region)) as? ActiveSelection)
        defer { session.close() }
        let stage = session.stages[0], area = CGRect(x: 100, y: 60, width: 200, height: 80)
        for (type, x, y) in [(NSEvent.EventType.leftMouseDown, 100, 60), (.leftMouseDragged, 300, 140), (.leftMouseUp, 300, 140)] as [(NSEvent.EventType, CGFloat, CGFloat)] {
            stage.panel.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: x / 2, y: 200 - y / 2), modifierFlags: [], timestamp: 0, windowNumber: stage.panel.windowNumber,
                                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        #expect(session.target == .region(area, on: small.screens()[0].display))
        var shown: CGImage?
        #expect(await eventually {
            shown = ownWindow(stage.panel)
            return shown.map { isBright($0, 200, 100) && !isBright($0, 200, 300) } ?? false
        })
        let image = try #require(shown)
        #expect(image.width == 600 && image.height == 400)
        for x in [area.minX, area.maxX - 1] { for y in [area.minY + 20, area.maxY - 20] { #expect(isBright(image, x, y), "\(x),\(y)") } }
        // 角标整个在选区外：最左一列从头到尾、右边两个角都是原样。
        for y in stride(from: area.minY, to: area.maxY, by: 1) { #expect(isBright(image, area.minX, y), "左 \(y)") }
        for y in [area.minY, area.maxY - 1] { #expect(isBright(image, area.maxX - 1, y), "右 \(y)") }
        // 四个角标都画出来了，两臂各看一点；边的中段没有。
        for (x, dx) in [(area.minX, 1), (area.maxX - 1, -1)] as [(CGFloat, CGFloat)] {
            for (y, dy) in [(area.minY, 1), (area.maxY - 1, -1)] as [(CGFloat, CGFloat)] {
                #expect(isYellow(image, x - dx * 6, y + dy * 20) && isYellow(image, x + dx * 20, y - dy * 6), "\(x),\(y)")
            }
            #expect(!isYellow(image, x - dx * 6, area.midY))
        }
        for (x, y) in [(area.minX - 12, 100), (area.maxX + 12, 100), (200, area.maxY + 12), (200, 390), (20, 20)] as [(CGFloat, CGFloat)] { #expect(!isBright(image, x, y), "\(x),\(y)") }
    }
    @Test func 指向的窗口不压暗_框在它外侧() async throws {
        let area = CGRect(x: 200, y: 150, width: 240, height: 150), window = WindowCandidate(window: .init(number: 11, processID: 1), frame: area)
        let center = SelectionCenter(capture: Still(windows: [window]), curtain: Curtain(), events: SystemEventMonitor(), environment: small)
        let session = try #require(try await center.service(for: ledger.host).begin(SelectionOptions(mode: .window)) as? ActiveSelection)
        defer { session.close() }
        let stage = session.stages[0]
        stage.view.send(.moved(CGPoint(x: 300, y: 220)))
        var shown: CGImage?
        #expect(await eventually {
            shown = ownWindow(stage.panel)
            return shown.map { isBright($0, 320, 220) && !isBright($0, 40, 350) } ?? false
        })
        let image = try #require(shown)
        for (x, y) in [(area.minX, 220), (area.maxX - 1, 220), (300, area.minY), (300, area.maxY - 1)] as [(CGFloat, CGFloat)] { #expect(isBright(image, x, y), "\(x),\(y)") }
        for (x, y) in [(area.minX - 4, 220), (area.maxX + 4, 220), (area.minX - 20, 220), (300, area.minY - 20)] as [(CGFloat, CGFloat)] { #expect(!isBright(image, x, y), "\(x),\(y)") }
    }
    @Test func 点定一扇后指向与它相交的另一扇_框不横穿点定的那扇() async throws {
        let chosen = CGRect(x: 200, y: 150, width: 240, height: 150), other = CGRect(x: 80, y: 80, width: 200, height: 150)
        let windows = [chosen, other].enumerated().map { WindowCandidate(window: .init(number: UInt32(11 + $0), processID: 1), frame: $1) }
        let center = SelectionCenter(capture: Still(windows: windows), curtain: Curtain(), events: SystemEventMonitor(), environment: small)
        let session = try #require(try await center.service(for: ledger.host).begin(SelectionOptions(mode: .window)) as? ActiveSelection)
        defer { session.close() }
        let stage = session.stages[0]
        stage.view.send(.down(CGPoint(x: 400, y: 280))); stage.view.send(.up)
        stage.view.send(.moved(CGPoint(x: 120, y: 120)))
        #expect(session.target == .window(windows[0].window) && stage.view.scene.outline == other)
        var shown: CGImage?
        #expect(await eventually {
            shown = ownWindow(stage.panel)
            return shown.map { isYellow($0, 120, other.maxY + 4) } ?? false   // 点定的那扇以外照常有框
        })
        let image = try #require(shown)
        #expect(isYellow(image, other.maxX + 4, chosen.minY - 4) && isYellow(image, chosen.minX - 4, other.maxY + 4))   // 两框交叉处没有缺口
        // 一横一竖穿过两条相交的边，黄框与墨线都不许有。
        for x in stride(from: chosen.minX, to: chosen.maxX, by: 1) { #expect(isBright(image, x, 190), "横 \(x)") }
        for y in stride(from: chosen.minY, to: chosen.maxY, by: 1) { #expect(isBright(image, 240, y), "竖 \(y)") }
    }
    /// 没有压暗的原画面，见 `Still`。
    private func isBright(_ image: CGImage, _ x: CGFloat, _ y: CGFloat) -> Bool { isNear(pixel(image, Int(x), Int(y)), [51, 128, 179]) }
    private func isYellow(_ image: CGImage, _ x: CGFloat, _ y: CGFloat) -> Bool {
        isNear(pixel(image, Int(x), Int(y)), NSColor.brandYellow.usingColorSpace(.sRGB).map { [$0.redComponent, $0.greenComponent, $0.blueComponent].map { UInt8(($0 * 255).rounded()) } } ?? [])
    }
    private func isNear(_ value: [UInt8], _ wanted: [UInt8]) -> Bool { !wanted.isEmpty && zip(value, wanted).allSatisfy { abs(Int($0) - Int($1)) <= 12 } }
    /// 一块 300×200 点的假屏幕，2 倍。
    private let small = SelectionEnvironment(
        screens: { [SelectionScreen(display: .init(id: 1, uuid: "小", pixelWidth: 600, pixelHeight: 400, scale: 2), frame: CGRect(x: 80, y: 80, width: 300, height: 200))] },
        pointer: { .zero }, isCurrent: { _ in true }, sleep: { _ in }, windowCheck: .seconds(1))
    /// 读回自己的窗口不需要授权。这个旧接口在新 SDK 里已隐藏，只在测试里用；拿不到时返回 nil。
    private func ownWindow(_ window: NSWindow) -> CGImage? {
        typealias Read = @convention(c) (CGRect, CGWindowListOption, CGWindowID, CGWindowImageOption) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(symbol, to: Read.self)(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution])?.takeRetainedValue()
    }

    /// 真实的钟与按键。
    @Test func 倒计时小窗按Esc即取消_不采集() async throws {
        let center = SelectionCenter(capture: Still(), curtain: Curtain(), events: SystemEventMonitor()), service = center.service(for: ledger.host)
        let task = Task { await result { () async throws(ActionError) in _ = try await service.begin(SelectionOptions(mode: .region, delay: .three)) } }
        #expect(await eventually { overlays.first?.isKeyWindow == true })
        let panel = try #require(overlays.first)
        #expect(panel.allowsToolTipsWhenApplicationIsInactive)
        press(53, "\u{1b}", in: panel)
        guard case .failure(.cancelled) = await task.value else { Issue.record("没有取消"); return }
        #expect(overlays.isEmpty && ledger.entries().isEmpty)
    }
}

@MainActor @Suite struct 本机窗口选区 {
    @Test func 点按侧栏直接选中_移出后恢复窗口范围() async throws {
        let display = ScreenTarget.Display(id: 1, uuid: "屏幕", pixelWidth: 1600, pixelHeight: 1000, scale: 2)
        let screen = SelectionScreen(display: display, frame: CGRect(x: 0, y: 0, width: 800, height: 500))
        let frame = CGRect(x: 100, y: 60, width: 1300, height: 800), sidebar = CGRect(x: 100, y: 60, width: 368, height: 800)
        let window = WindowCandidate(window: .init(number: 123, processID: getpid()), frame: frame, regions: [sidebar])
        let environment = SelectionEnvironment(screens: { [screen] }, pointer: { CGPoint(x: 150, y: 250) },
                                               isCurrent: { _ in true }, sleep: { _ in }, windowCheck: .seconds(1), isUnseen: true)
        let center = SelectionCenter(capture: Still(windows: [window]), curtain: Curtain(), events: SystemEventMonitor(), environment: environment)
        let ledger = Ledger()
        let session = try #require(try await center.service(for: ledger.host).begin(SelectionOptions(mode: .region)) as? ActiveSelection)
        defer { session.close() }
        let view = session.stages[0].view, point = CGPoint(x: 205, y: 230)
        view.send(.moved(point))
        #expect(view.scene.outline == sidebar)
        view.send(.moved(CGPoint(x: 670, y: 230)))
        #expect(view.scene.outline == frame)
        view.send(.moved(point)); view.send(.down(point)); view.send(.up)
        #expect(session.target == .region(sidebar, on: display))
        let image = try await session.image()
        defer { image.release() }
        #expect(image.width == 368 && image.height == 800)
    }
}
