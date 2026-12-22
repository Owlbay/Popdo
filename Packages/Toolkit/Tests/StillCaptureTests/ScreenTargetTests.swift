import AppKit
import Contracts
@testable import StillCapture
import Testing
import ToolkitTestSupport

/// 只用不需要授权的系统接口，窗口都是自己开的。
@MainActor @Suite(.serialized) struct 屏幕与窗口身份 {
    func window(_ frame: CGRect) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .systemTeal
        window.orderFrontRegardless()
        return window
    }
    func target(_ window: NSWindow, process: pid_t = getpid()) -> ScreenTarget {
        .window(.init(number: CGWindowID(window.windowNumber), processID: process))
    }

    @Test func 显示器尺寸为像素_编号被复用或换了分辨率即失效() throws {
        let display = try #require(ScreenTargets.displays().first)
        let bounds = CGDisplayBounds(display.id)
        #expect(CGFloat(display.pixelWidth) == bounds.width * display.scale && CGFloat(display.pixelHeight) == bounds.height * display.scale)
        #expect(ScreenTargets.isCurrent(.display(display)) && ScreenTargets.isCurrent(.region(CGRect(x: 0, y: 0, width: 1, height: 1), on: display)))
        var other = display; other.uuid = "另一块屏"
        #expect(!ScreenTargets.isCurrent(.display(other)))
        other = display; other.pixelWidth -= 2
        #expect(!ScreenTargets.isCurrent(.display(other)))
        other = display; other.id = 987_654
        #expect(!ScreenTargets.isCurrent(.display(other)))
    }

    @Test func 窗口收起或换了进程即失效_被遮住仍有效() async {
        let below = window(CGRect(x: 60, y: 60, width: 40, height: 40)), above = window(CGRect(x: 60, y: 60, width: 40, height: 40))
        defer { below.close(); above.close() }
        #expect(await eventually { ScreenTargets.isCurrent(target(below)) && ScreenTargets.isCurrent(target(above)) })
        #expect(!ScreenTargets.isCurrent(target(above, process: 1)))
        above.orderOut(nil)   // 只是收起，编号还在
        #expect(await eventually { !ScreenTargets.isCurrent(target(above)) } && ScreenTargets.isCurrent(target(below)))
    }

    @Test func 重叠窗口由前到后_全透明的不算() async {
        let below = window(CGRect(x: 60, y: 60, width: 40, height: 40)), above = window(CGRect(x: 80, y: 80, width: 40, height: 40))
        let ghost = window(CGRect(x: 60, y: 60, width: 80, height: 80)); ghost.alphaValue = 0
        defer { for window in [below, above, ghost] { window.close() } }
        func mine() -> [Int] { SystemStillCapture.frontToBack().filter { $0.process == getpid() }.map { Int($0.number) } }
        #expect(await eventually { mine() == [above.windowNumber, below.windowNumber] })
        below.orderFrontRegardless()
        #expect(await eventually { mine() == [below.windowNumber, above.windowNumber] })
    }

    @Test func 能选的窗口含置顶浮动窗口_不含系统层_占位窗口与本应用() async {
        let normal = window(CGRect(x: 60, y: 60, width: 40, height: 40)), floating = window(CGRect(x: 60, y: 60, width: 40, height: 40))
        let status = window(CGRect(x: 60, y: 60, width: 40, height: 40)), speck = window(CGRect(x: 60, y: 60, width: 1, height: 1))
        floating.level = .floating; status.level = .statusBar
        defer { for window in [normal, floating, status, speck] { window.close() } }
        let all = [normal, floating, status, speck].map { CGWindowID($0.windowNumber) }
        #expect(await eventually { Set(SystemStillCapture.frontToBack().filter { $0.process == getpid() }.map(\.number)) == Set(all) })
        #expect(await eventually { SystemStillCapture.selectable(excluding: 0).filter(all.contains) == [all[1], all[0]] })
        #expect(SystemStillCapture.selectable(excluding: getpid()).allSatisfy { !all.contains($0) })
        // 程序坞常驻一扇盖满屏幕的透明窗口，混进来就什么都选不中了。
        let docks = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").map(\.processIdentifier)
        let theirs = SystemStillCapture.frontToBack().filter { docks.contains($0.process) }.map(\.number)
        #expect(SystemStillCapture.selectable(excluding: 0).allSatisfy { !theirs.contains($0) })
    }

    /// 已授权的机器上跳过；真实采集另见 AppTests 的「真机采集」。
    @Test(.enabled(if: !CGPreflightScreenCaptureAccess())) func 没有授权时如实报告_不弹窗_不采集() async throws {
        let service = SystemStillCapture(), display = try #require(ScreenTargets.displays().first)
        #expect(throws: ActionError.needsPermission(.screenCapture)) { try service.checkAccess() }
        await #expect(throws: ActionError.needsPermission(.screenCapture)) { _ = try await service.windows(on: display) }
        await #expect(throws: ActionError.needsPermission(.screenCapture)) { _ = try await service.capture(.display(display)) }
    }
}
