extension Registration {
    /// 外观、主题与语言，和装着它们的「通用」页。启动时先换好，再出现窗口。
    static let hostAppearance = Registration(launch: {
        $0.appearance.start()
        // 宿主组件要先在：没有实例时命令中心不问可用与否，已经选着的那一种也会列出来。
        if $0.shell != nil { _ = try? $0.runtime.activate(.host) }   // 能力表不留住外壳，没有外壳时去取会崩
    }, pages: { [GeneralPage.entry($0.appearance, login: $0.login, favorites: $0.favorites, language: $0.language, version: $0.version)] })
}
