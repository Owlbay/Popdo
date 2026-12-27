import Foundation
@testable import CaptureShot
import Testing
import Words

/// 默认文件名跟界面语言，日期部分不变。
@MainActor @Suite struct 截图文件名 {
    private static func matches(_ prefix: String) -> Bool {
        Shot.fileName().wholeMatch(of: try! Regex("\(prefix) \\d{4}-\\d\\d-\\d\\d \\d\\d\\.\\d\\d\\.\\d\\d")) != nil
    }

    @Test(.enabled(if: Words.language == .zhHans && !Words.isLong)) func 中文界面() { #expect(Self.matches("截图")) }
    /// 界面语言一个进程只定一次，另起一个英文的。
    @Test func 英文界面() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            await MainActor.run { #expect(Self.matches("Screenshot")) }
        }
    }
}
