extension Registration {
    /// 外观与主题。启动时先换好，再出现窗口。
    static let hostAppearance = Registration(launch: { $0.appearance.start() }, pages: { [GeneralPage.entry($0.appearance)] })
}
