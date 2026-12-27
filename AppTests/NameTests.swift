import Foundation
import Testing

@Suite struct 名称与图标 {
    private func info(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }

    @Test func 显示名改了_标识符不动() {
        #expect(info("CFBundleDisplayName") == "Popdo")
        #expect(info("CFBundleIdentifier") == "local.popdo.app")
    }

    /// 没有它，第一次请求麦克风时系统会直接结束应用。
    @Test func 写明了麦克风的用途() {
        #expect(info("NSMicrophoneUsageDescription") == "听写和录屏时才收音。")
    }

    /// 同上。界面用的几项也在：手写的属性表与自动生成的合成了一份，没有互相顶掉。
    @Test func 写明了语音识别的用途() {
        #expect(info("NSSpeechRecognitionUsageDescription") == "在这台电脑上把你说的话转成文字，不会上传。")
        #expect(Bundle.main.object(forInfoDictionaryKey: "LSUIElement") as? Bool == true)
    }

    /// 两种都要声明：只有 en 时 `Words` 按「什么都没声明」处理，仍显示中文。
    @Test func 主程序包有中英两份_显示名与两条用途都在() throws {
        #expect(Set(Bundle.main.localizations).subtracting(["Base"]) == ["zh-Hans", "en"])
        let wanted = [
            "zh-Hans": ["Popdo", "听写和录屏时才收音。", "在这台电脑上把你说的话转成文字，不会上传。"],
            "en": ["Popdo", "Popdo uses the microphone only while you dictate or record your screen.", "Popdo turns your speech into text on this Mac. Nothing is uploaded."],
        ]
        for (language, texts) in wanted {
            let table = try #require(systemText("InfoPlist", language))
            #expect(["CFBundleDisplayName", "NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription"].map { table[$0] } == texts)
        }
    }

    /// 用途说明从实物里取全，以后新加一条忘了写英文就会在这里失败。
    @Test func 每条用途说明都有中英两份() throws {
        let texts = try #require(Bundle.main.infoDictionary).filter { $0.key.hasSuffix("UsageDescription") }.compactMapValues { $0 as? String }
        let zh = try #require(systemText("InfoPlist", "zh-Hans")), en = try #require(systemText("InfoPlist", "en"))
        #expect(texts.count >= 7)
        #expect(texts.keys.filter { zh[$0] == nil || en[$0] == nil || en[$0] == zh[$0] }.isEmpty)
        for (key, text) in zh where key != "CFBundleDisplayName" { #expect(texts[key] == text, "\(key) 与 App.xcconfig 里的中文不一样") }
    }

    /// 规格第 3 节的表，繁体不算简体的近亲。都对不上时，这个接口总答英文，不看开发语言；真正启动看的是开发语言，由第一句保证。
    @Test(arguments: [
        (["zh-Hans-CN"], "zh-Hans"), (["en-GB"], "en"), (["fr", "en"], "en"), (["ja", "zh-Hans-JP"], "zh-Hans"),
        (["ja"], "en"), (["fr"], "en"), (["zh-Hant-TW"], "en"), (["zh-Hant-TW", "en-TW"], "en"),
    ]) func 按用户的语言次序选一种_都对不上用英文(languages: [String], language: String) {
        #expect(info("CFBundleDevelopmentRegion") == "en")
        #expect(Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: languages).first == language)
    }

    @Test func 图标编进了包() {
        #expect(info("CFBundleIconName") == "AppIcon")
        #expect(Bundle.main.url(forResource: "Assets", withExtension: "car") != nil)
    }
}

/// 产物里由系统显示的那几张表，直接读文件：没有的键就是没有，不会退回别的语言。
func systemText(_ table: String, _ language: String) -> [String: String]? {
    Bundle.main.url(forResource: table, withExtension: "strings", subdirectory: nil, localization: language).flatMap { NSDictionary(contentsOf: $0) as? [String: String] }
}
