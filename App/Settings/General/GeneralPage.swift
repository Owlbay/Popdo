import AppKit
import AppWords
import struct Contracts.SearchNames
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
            PageHeader(tr("通用")) { if let version { Text(version).font(.system(size: 12)).foregroundStyle(.quiet).accessibilityLabel(tr("版本 \(version)")) } }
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

    private static var loginItem: SidebarEntry.Component {
        let other = synonyms("开机启动、自动启动")
        return .init(title: LoginRow.title, aliases: other.words, searchNames: SearchNames(LoginRow.words, other), mark: Mark.login)
    }
    private static var favoritesItem: SidebarEntry.Component {
        let other = synonyms("固定")
        return .init(title: FavoritesSection.title, aliases: other.words, searchNames: SearchNames(name("菜单栏常用项"), other), mark: Mark.favorites)
    }

    static func entry(_ appearance: AppearanceCenter, login: LoginItemModel? = nil, favorites: FavoritesStore? = nil, version: String? = nil) -> SidebarEntry {
        let items = AppearanceRows.searchItems(appearance)
            + (login?.isSupported == true ? [loginItem] : [])
            + (favorites == nil ? [] : [favoritesItem])
        let page = name("通用")
        return SidebarEntry("general", page.text, symbol: "gearshape", section: .general, searchNames: SearchNames(page), components: items) {
            GeneralPage(appearance: appearance, login: login, favorites: favorites, version: version)
        }
    }
}
