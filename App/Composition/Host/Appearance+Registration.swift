extension Registration {
    /// 外观与主题，和装着它们的「通用」页。启动时先换好，再出现窗口。
    static let hostAppearance = Registration(launch: { $0.appearance.start() }, pages: { [GeneralPage.entry($0.appearance, login: $0.login, favorites: $0.favorites, version: $0.version)] })
}
