import Contracts
import CoreGraphics
import TranslateCommon

package struct PanelPreferences: Codable, Equatable {
    /// 「译成」；nil 是跟随系统首选语言。
    package var target: LanguageID?
    /// 窗口内容的宽、高。
    package var size: [Double]?
    /// 停止输入后自动翻译；nil 是开。
    package var autoTranslates: Bool?
    package init(target: LanguageID? = nil, size: [Double]? = nil, autoTranslates: Bool? = nil) { self.target = target; self.size = size; self.autoTranslates = autoTranslates }

    @MainActor package static func load(_ store: (any Preferences)?) -> PanelPreferences {
        ((try? store?.load(PanelPreferences.self) { _, _ in throw ActionError.stale }) ?? nil) ?? PanelPreferences()
    }
    /// 设置页改语言、窗口改尺寸，各改各的一项，所以每次先读再写。
    @MainActor package static func update(_ store: (any Preferences)?, _ change: (inout PanelPreferences) -> Void) {
        var value = load(store)
        change(&value)
        try? store?.save(value)
    }
    package var windowSize: CGSize { size.flatMap { $0.count == 2 ? PanelLayout.clamp(CGSize(width: $0[0], height: $0[1])) : nil } ?? PanelLayout.standard }
}
