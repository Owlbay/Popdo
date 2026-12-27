import AppKit
import Look
import SwiftUI
import Words

/// 「系统翻译」下面的一行。语言包归系统管，这里只带路，不查也不显示装了哪些。
public struct LanguagePacksRow: View {
    /// 「语言与地区」，翻译语言的入口在它最下面；没有直达那一块的公开地址。
    static let settings = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension")!
    private let open: (URL) -> Void
    public init() { self.init { NSWorkspace.shared.open($0) } }
    init(open: @escaping (URL) -> Void) { self.open = open }

    public var body: some View {
        SettingsRow(.action, tr("语言包")) { Button(tr("管理…")) { open(Self.settings) }.accessibilityLabel(tr("管理语言包")) }
            .padding(EdgeInsets(top: -4, leading: 0, bottom: 6, trailing: 0))   // 画板上比动作行离组件名近一些
    }
}
