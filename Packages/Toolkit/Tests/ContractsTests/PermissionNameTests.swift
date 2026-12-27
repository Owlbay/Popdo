@testable import Contracts
import Testing
@testable import Words

/// 系统语言、界面语言、系统版本都由用例指定，在哪台电脑上跑都一样。
@Suite struct 权限的名字 {
    private static func reader(_ system: [String], _ interface: Language) -> (String.LocalizationValue) -> String {
        { Words.systemText($0, in: .module, system: system, interface: interface) }
    }
    private func names(_ system: [String], _ interface: Language, isRenamed: Bool) -> [String] {
        Permission.allCases.map { $0.nameInSettings(isRenamed: isRenamed, systemName: Self.reader(system, interface)) } + [Permission.settingsPath(isRenamed: isRenamed, systemName: Self.reader(system, interface))]
    }
    private let old = ["录屏与系统录音", "麦克风", "语音识别", "辅助功能", "系统设置 › 隐私与安全性"], new = ["录屏与系统录音", "麦克风", "语音识别", "无障碍", "系统设置 › 隐私与安全"]
    private let english = ["Screen & System Audio Recording", "Microphone", "Speech Recognition", "Accessibility", "System Settings › Privacy & Security"]

    @Test func 系统英文界面中文时是英文_系统版本不影响() {
        for isRenamed in [false, true] { #expect(names(["en-US", "zh-Hans-US"], .zhHans, isRenamed: isRenamed) == english) }
    }
    @Test(arguments: [["zh-Hans-CN"], ["ja-JP", "en-JP"], ["ja-JP"]]) func 系统中文或日文_界面中文时是中文_按版本取新旧(_ system: [String]) {
        #expect(names(system, .zhHans, isRenamed: false) == old && names(system, .zhHans, isRenamed: true) == new)
    }
    @Test func 系统中文界面英文时仍是中文_系统日文时是英文() {
        #expect(names(["zh-Hans-CN"], .en, isRenamed: true) == new && names(["ja-JP"], .en, isRenamed: true) == english)
    }
    /// 在这台电脑上真正取到的，是那几种里的一种；版本判断没有写反。
    @Test(.enabled(if: !Words.isLong)) func 真正取到的跟着这台电脑() {
        let isRenamed = if #available(macOS 27, *) { true } else { false }
        #expect(Permission.allCases.map(\.nameInSettings) + [Permission.settingsPath] == names(Words.systemLanguages, Words.language, isRenamed: isRenamed))
    }
    @Test(.enabled(if: !Words.isLong)) func 短名只有录屏不同_跟界面语言() {
        #expect(Permission.screenCapture.shortName == (Words.language == .en ? "Screen Recording" : "录屏"))
        for permission in Permission.allCases where permission != .screenCapture { #expect(permission.shortName == permission.nameInSettings) }
    }
    @Test(.enabled(if: !Words.isLong)) func 新旧两个名字_两种语言都查得到() {
        #expect(Set(Permission.accessibility.searchNames) == ["无障碍", "辅助功能", "Accessibility"] && Permission.accessibility.searchNames.count == 3)
        #expect(Set(Permission.settingsSearchNames) == ["隐私与安全", "隐私与安全性", "Privacy & Security"])
        #expect(Set(Permission.screenCapture.searchNames) == ["录屏", "Screen Recording", "录屏与系统录音", "Screen & System Audio Recording"])
        for permission in Permission.allCases { #expect(Set(permission.searchNames).isSuperset(of: [permission.shortName, permission.nameInSettings])) }
    }
}
