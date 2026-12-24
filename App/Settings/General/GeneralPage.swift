import AppKit
import Look
import SwiftUI

/// 设置里的「通用」页（画板 BaseGeneral；最上面的外观与主题见 specs/interface/theme.md）。
struct GeneralPage: View {
    private enum Mark { case login, favorites }
    let appearance: AppearanceCenter
    /// 没有给的那几样不显示。
    var login: LoginItemModel?, favorites: FavoritesStore?, version: String?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("通用") { if let version { Text(version).font(.system(size: 12)).foregroundStyle(.quiet).accessibilityLabel("版本 \(version)") } }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: cardGroupSpacing) {
                        AppearanceRows(center: appearance)
                        if let login, login.isSupported { CardGroup { LoginRow(model: login) }.searchMark(Mark.login) }
                        if let favorites { FavoritesSection(store: favorites).searchMark(Mark.favorites) }
                    }
                    .padding(EdgeInsets(top: 4, leading: 24, bottom: 24, trailing: 24))
                }
                // 窗口矮时，满了的那句提示也要看得见。
                .onChange(of: favorites?.isOverLimit == true, initial: true) { _, isOver in if isOver { proxy.scrollTo(AnyHashable(Mark.favorites), anchor: .top) } }
            }
        }
        .onAppear { login?.read(); favorites?.start() }
        .onDisappear { favorites?.stop() }
        // 用户去系统设置允许或关掉以后再回来。
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in login?.read() }
    }

    static func entry(_ appearance: AppearanceCenter, login: LoginItemModel? = nil, favorites: FavoritesStore? = nil, version: String? = nil) -> SidebarEntry {
        let items = AppearanceRows.searchItems(appearance)
            + (login?.isSupported == true ? [SidebarEntry.Component(title: LoginRow.title, aliases: ["开机启动", "自动启动"], mark: Mark.login)] : [])
            + (favorites == nil ? [] : [SidebarEntry.Component(title: FavoritesSection.title, aliases: ["固定"], mark: Mark.favorites)])
        return SidebarEntry("general", "通用", symbol: "gearshape", section: .general, components: items) {
            GeneralPage(appearance: appearance, login: login, favorites: favorites, version: version)
        }
    }
}
