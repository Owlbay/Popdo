import Foundation
import Testing

@Suite struct 名称与图标 {
    private func info(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }

    @Test func 显示名改了_标识符不动() {
        #expect(info("CFBundleDisplayName") == "一下")
        #expect(info("CFBundleIdentifier") == "local.mactoolkit.app")
    }

    @Test func 图标编进了包() {
        #expect(info("CFBundleIconName") == "AppIcon")
        #expect(Bundle.main.url(forResource: "Assets", withExtension: "car") != nil)
    }
}
