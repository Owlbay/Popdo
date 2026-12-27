import AppKit
@testable import CapturePin
import Testing
import ToolkitTestSupport
import Words

/// 默认文件名跟界面语言，日期部分不变。
@MainActor @Suite struct 贴图文件名 {
    private static func matches(_ prefix: String) throws -> Bool {
        _ = NSApplication.shared
        let bench = Bench(plugin: "capture", PinComponent.self)
        _ = try bench.runtime.activate("capture.pin")
        let name = try #require(bench.instance(PinComponent.self)).nextFileName()
        return name.wholeMatch(of: try Regex("\(prefix) \\d{4}-\\d\\d-\\d\\d \\d\\d\\.\\d\\d\\.\\d\\d")) != nil
    }

    @Test(.enabled(if: Words.language == .zhHans && !Words.isLong)) func 中文界面() throws { #expect(try Self.matches("贴图")) }
    /// 界面语言一个进程只定一次，另起一个英文的。
    @Test func 英文界面() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            let found = try await MainActor.run { try Self.matches("Pin") }
            #expect(found)
        }
    }
}
