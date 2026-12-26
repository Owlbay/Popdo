import AppKit
@testable import CapturePin
import Contracts
import Testing
import ToolkitTestSupport
import Words

/// 没有权限时说清去哪里允许，与截图、编辑同一句。
@MainActor @Suite struct 贴图没有权限 {
    @Test(.enabled(if: Words.language == .zhHans && !Words.isLong)) func 中文() {
        for permission in Permission.allCases { #expect(PinComponent.text(for: .needsPermission(permission)) == "缺少权限，在「\(Permission.settingsPath)」里允许") }
    }
    @Test func 英文() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            await MainActor.run { #expect(PinComponent.text(for: .needsPermission(.screenCapture)) == "Permission needed. Allow it in \(Permission.settingsPath).") }
        }
    }
}

/// 贴图的旁白说明要说清按 Esc 会怎样：键盘回到原来的应用。
@MainActor @Suite struct 贴图旁白说明 {
    /// 拉着幕布钉，贴图不上屏幕。
    private static func help() async throws -> String? {
        _ = NSApplication.shared
        let bench = Bench(plugin: "capture", PinComponent.self)
        let lift = bench.curtain.draw(); defer { lift() }
        _ = try bench.runtime.activate("capture.pin")
        try await bench.run("capture.pin.pin", from: .intake, input: .text("甲"))
        let component = try #require(bench.instance(PinComponent.self))
        defer { component.pins.forEach(component.close) }
        return component.pins[0].panel.contentView?.accessibilityHelp()
    }

    /// 界面语言一个进程只定一次，另起一个英文的。
    @Test func 英文说清Esc回到应用() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            let help = try await Self.help()
            #expect(help?.hasSuffix("Esc to return to the previous app") == true)
        }
    }
}
