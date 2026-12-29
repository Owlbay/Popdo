import AppKit
import Contracts
@testable import Popdo
@testable import Selection
@testable import StillCapture
import Testing

/// 真机采集。需要屏幕录制授权，默认跳过；测试自己不请求授权、不弹窗。先在系统设置里允许 Popdo，再运行：
///
///     TEST_RUNNER_POPDO_REAL_CAPTURE=1 xcodebuild -scheme Popdo -destination 'platform=macOS,arch=arm64' \
///         -derivedDataPath build/DerivedData test -only-testing:AppTests/真机采集
///
/// 只拍自己开的几扇小窗，每块连着的屏幕各走一遍。要覆盖两种缩放，先接好一块 1 倍屏和一块 2 倍屏。
@MainActor @Suite(.serialized, .ownsScreen, .enabled(if: ProcessInfo.processInfo.environment["POPDO_REAL_CAPTURE"] == "1"))
struct 真机采集 {
    /// 不排除任何应用，才能拿自己的窗口当目标。
    let any = SystemStillCapture(ownProcess: 0)
    let screens = SelectionEnvironment.system.screens()

    init() throws {
        try #require(CGPreflightScreenCaptureAccess(), "没有屏幕录制授权：在「系统设置 › 隐私与安全性 › 录屏与系统录音」里允许 Popdo 后重试")
        print("覆盖的缩放：", Set(screens.map(\.display.scale)).sorted())
    }

    @Test func 整屏像素尺寸正确_窗口边缘不差一个像素() async throws {
        for screen in screens {
            let window = try await CheckWindow.shown(on: screen, at: CGPoint(x: 120, y: 130)), area = window.pixels(on: screen)
            defer { window.close() }
            let frame = try await any.capture(.display(screen.display))
            #expect(frame.image.width == screen.display.pixelWidth && frame.image.height == screen.display.pixelHeight && frame.scale == screen.display.scale)
            let image = try ImageRef(copying: frame.image, crop: area, scale: frame.scale, owner: Ledger().host)
            defer { image.release() }
            window.check(try image.cgImage(), scale: screen.display.scale)
            // 往外一个像素就不再是这扇窗口。
            let (left, top) = (Int(area.minX), Int(area.minY)), (right, bottom) = (Int(area.maxX), Int(area.maxY)), middle = Int(area.midY)
            for (x, y) in [(left - 1, middle), (right, middle), (Int(area.midX), top - 1), (Int(area.midX), bottom)] {
                #expect(!CheckWindow.isPattern(pixel(frame.image, x, y)), "\(screen.display.scale) 倍屏 \(x),\(y)")
            }
        }
    }

    @Test func 重叠窗口命中上面那扇_单窗截图不带阴影与别的窗口() async throws {
        for screen in screens {
            let below = try await CheckWindow.shown(on: screen, at: CGPoint(x: 120, y: 130)), above = try await CheckWindow.shown(on: screen, at: CGPoint(x: 160, y: 160))
            defer { below.close(); above.close() }
            let windows = try await any.windows(on: screen.display), point = CGPoint(x: above.pixels(on: screen).minX + 5, y: above.pixels(on: screen).minY + 5)
            #expect(below.pixels(on: screen).contains(point))
            #expect(windows.first { $0.frame.contains(point) }?.window == above.identity)
            #expect(windows.first { $0.window == above.identity }?.frame == above.pixels(on: screen))
            for window in [above, below] {   // 被遮住的那扇也要完整
                let frame = try await any.capture(.window(window.identity))
                #expect(frame.scale == screen.display.scale)
                window.check(frame.image, scale: screen.display.scale)
            }
        }
    }

    @Test func 置顶的浮动窗口也能命中并单独采集() async throws {
        for screen in screens {
            let floating = try await CheckWindow.shown(on: screen, at: CGPoint(x: 120, y: 130), level: .floating), below = try await CheckWindow.shown(on: screen, at: CGPoint(x: 160, y: 160))
            defer { floating.close(); below.close() }
            let area = below.pixels(on: screen), point = CGPoint(x: area.minX + 5, y: area.minY + 5)
            #expect(floating.pixels(on: screen).contains(point))
            #expect(try await any.windows(on: screen.display).first { $0.frame.contains(point) }?.window == floating.identity)   // 后开的普通窗口仍在它下面
            for window in [floating, below] { window.check(try await any.capture(.window(window.identity)).image, scale: screen.display.scale) }
        }
    }

    @Test func 正式配置排除本应用_列表与画面里都没有() async throws {
        let service = SystemStillCapture()
        for screen in screens {
            let window = try await CheckWindow.shown(on: screen, at: CGPoint(x: 120, y: 130)), area = window.pixels(on: screen)
            defer { window.close() }
            #expect(try await service.canExcludeOwnWindows())
            #expect(try await service.windows(on: screen.display).allSatisfy { $0.window != window.identity })
            let frame = try await service.capture(.display(screen.display))
            #expect(!CheckWindow.isPattern(pixel(frame.image, Int(area.minX) + 1, Int(area.midY))))
        }
    }

    @Test func 只放行指定窗口_不拍进其他浮窗() async throws {
        let screen = try #require(screens.first)
        let allowed = try await CheckWindow.shown(on: screen, at: CGPoint(x: 110, y: 130))
        defer { allowed.close() }
        let hidden = try await CheckWindow.shown(on: screen, at: CGPoint(x: 250, y: 130), level: .floating)
        defer { hidden.close() }
        let service = SystemStillCapture { (allowed.identity.number, [CGRect(x: 0, y: 0, width: 20, height: 60)]) }
        let candidates = try await service.windows(on: screen.display)
        let hit = try #require(candidates.first { $0.window == allowed.identity })
        #expect(hit.regions.first?.width == 20 * screen.display.scale)
        #expect(!candidates.contains { $0.window == hidden.identity })
        let image = try await service.capture(.display(screen.display)).image
        func visible(_ window: CheckWindow) -> Bool {
            let area = window.pixels(on: screen)
            return CheckWindow.isPattern(pixel(image, Int(area.midX), Int(area.midY)))
        }
        #expect(visible(allowed) && !visible(hidden))
    }

    @Test func 窗口关闭后采集报失效() async throws {
        let window = try await CheckWindow.shown(on: try #require(screens.first), at: CGPoint(x: 120, y: 130)), identity = window.identity
        window.close()
        #expect(await eventually { !ScreenTargets.isCurrent(.window(identity)) })
        await #expect(throws: ActionError.stale) { _ = try await any.capture(.window(identity)) }
    }
}

/// 80×60 点，四条边各一个像素宽的洋红，里面是青色，带系统阴影。
@MainActor final class CheckWindow: NSWindow {
    static let size = CGSize(width: 80, height: 60)
    private final class Pattern: NSView {
        override func draw(_ dirtyRect: NSRect) {
            NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1).setFill(); bounds.fill()
            let line = 1 / (window?.backingScaleFactor ?? 1)
            NSColor(srgbRed: 0, green: 1, blue: 1, alpha: 1).setFill(); bounds.insetBy(dx: line, dy: line).fill()
        }
    }
    /// - Parameter at: 离该屏左上角的点数。
    static func shown(on screen: SelectionScreen, at offset: CGPoint, level: NSWindow.Level = .normal) async throws -> CheckWindow {
        let origin = CGPoint(x: screen.frame.minX + offset.x, y: screen.frame.maxY - offset.y - size.height)
        let window = CheckWindow(contentRect: CGRect(origin: origin, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hasShadow = true
        window.level = level
        window.contentView = Pattern()
        window.orderFrontRegardless()
        window.displayIfNeeded()
        try #require(await eventually { ScreenTargets.isCurrent(.window(window.identity)) })
        try await Task.sleep(for: .milliseconds(200))   // 等窗口服务器把它合成上屏
        return window
    }
    var identity: ScreenTarget.Window { .init(number: CGWindowID(windowNumber), processID: getpid()) }
    func pixels(on screen: SelectionScreen) -> CGRect {
        CGRect(x: frame.minX - screen.frame.minX, y: screen.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
            .applying(CGAffineTransform(scaleX: screen.display.scale, y: screen.display.scale))
    }
    private static func isNear(_ value: [UInt8], _ red: Int, _ green: Int, _ blue: Int) -> Bool {
        abs(Int(value[0]) - red) < 60 && abs(Int(value[1]) - green) < 60 && abs(Int(value[2]) - blue) < 60 && value[3] == 255
    }
    static func isPattern(_ value: [UInt8]) -> Bool { isNear(value, 255, 0, 255) || isNear(value, 0, 255, 255) }

    /// 整张图恰好是这扇窗口：尺寸相符，最外一圈是洋红，往里一个像素就是青色。
    func check(_ image: CGImage, scale: CGFloat) {
        let width = Int(Self.size.width * scale), height = Int(Self.size.height * scale)
        #expect(image.width == width && image.height == height, "\(image.width)×\(image.height)")
        for (x, y) in [(width / 2, 0), (width / 2, height - 1), (0, height / 2), (width - 1, height / 2), (0, 0), (width - 1, height - 1)] {
            #expect(Self.isNear(pixel(image, x, y), 255, 0, 255), "边 \(x),\(y)：\(pixel(image, x, y))")
        }
        for (x, y) in [(width / 2, 1), (width / 2, height - 2), (1, height / 2), (width - 2, height / 2)] {
            #expect(Self.isNear(pixel(image, x, y), 0, 255, 255), "内 \(x),\(y)：\(pixel(image, x, y))")
        }
    }
}
