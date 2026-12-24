import Foundation
import Testing

@Suite struct 名称与图标 {
    private func info(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }

    @Test func 显示名改了_标识符不动() {
        #expect(info("CFBundleDisplayName") == "一下")
        #expect(info("CFBundleIdentifier") == "local.mactoolkit.app")
    }

    /// 没有它，第一次请求麦克风时系统会直接结束应用。
    @Test func 写明了麦克风的用途() {
        #expect(info("NSMicrophoneUsageDescription") == "听写和录屏时才收音。")
    }

    @Test func 图标编进了包() {
        #expect(info("CFBundleIconName") == "AppIcon")
        #expect(Bundle.main.url(forResource: "Assets", withExtension: "car") != nil)
    }
}
