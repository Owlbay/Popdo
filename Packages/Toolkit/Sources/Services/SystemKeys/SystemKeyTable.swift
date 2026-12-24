import Contracts

/// 系统设置「键盘快捷键」里的一项。
struct NamedKey: Sendable {
    let id: Int, title: String
    /// 系统默认的键，没有默认键的为 nil。
    let standard: KeyCombo?
    /// 默认键带不带地球仪键。方向键、功能键、翻页键只有这里分得出，见 `SystemKeyList.shortcuts(enabled:changes:)`。
    let globe: Bool
    /// 系统默认关着。用户没动过时不能拿它的默认键去认领别人的键。
    let off: Bool
    init(_ id: Int, _ title: String, _ keyCode: UInt16? = nil, _ modifiers: KeyCombo.Modifiers = [], globe: Bool = false, off: Bool = false) {
        self.id = id; self.title = title; standard = keyCode.map { KeyCombo($0, modifiers) }; self.globe = globe; self.off = off
    }
}

/// 名称与默认键取自 macOS 27.3 的系统设置，随产品内置，运行时不读系统的私有文件（规格决策 10）。
/// 次序照系统设置。名称照抄，用户要拿它去系统设置里找；只有两处不同：「App 快捷键」补了空格，系统写的「拷贝」照本产品用词写成「复制」。
enum SystemKeyTable {
    static let sections: [(title: String, keys: [NamedKey])] = [
        ("程序坞", [
            .init(52, "打开/关闭隐藏程序坞", 2, [.option, .command]),
        ]),
        ("显示器", [
            .init(53, "降低显示器亮度", 107, []),
            .init(54, "提高显示器亮度", 113, []),
        ]),
        ("调度中心", [
            .init(32, "调度中心", 126, .control),
            .init(163, "显示通知中心"),
            .init(175, "打开/关闭勿扰模式"),
            .init(33, "应用程序窗口", 125, .control),
            .init(36, "显示桌面", 103, []),
            .init(222, "打开/关闭台前调度"),
            .init(79, "向左移动一个空间", 123, .control),
            .init(81, "向右移动一个空间", 124, .control),
            .init(118, "切换到桌面1", 18, .control, off: true),
            .init(119, "切换到桌面2", 19, .control, off: true),
            .init(120, "切换到桌面3", 20, .control, off: true),
            .init(121, "切换到桌面4", 21, .control, off: true),
            .init(122, "切换到桌面5", 23, .control, off: true),
            .init(123, "切换到桌面6", 22, .control, off: true),
            .init(124, "切换到桌面7", 26, .control, off: true),
            .init(125, "切换到桌面8", 28, .control, off: true),
            .init(126, "切换到桌面9", 25, .control, off: true),
            .init(127, "切换到桌面10", 29, .control, off: true),
            .init(128, "切换到桌面11", 18, [.control, .option], off: true),
            .init(129, "切换到桌面12", 19, [.control, .option], off: true),
            .init(130, "切换到桌面13", 20, [.control, .option], off: true),
            .init(131, "切换到桌面14", 21, [.control, .option], off: true),
            .init(132, "切换到桌面15", 23, [.control, .option], off: true),
            .init(133, "切换到桌面16", 22, [.control, .option], off: true),
            .init(190, "快速备忘录", 12, [], globe: true),
            .init(260, "游戏叠层", 53, .command),
        ]),
        ("窗口", [
            .init(233, "最小化", 46, .command),
            .init(235, "缩放"),
            .init(237, "填充", 3, .control, globe: true),
            .init(238, "居中", 8, .control, globe: true),
            .init(239, "恢复上一个大小", 15, .control, globe: true),
            .init(240, "平铺左半部", 123, .control, globe: true),
            .init(241, "平铺右半部", 124, .control, globe: true),
            .init(242, "平铺上半部", 126, .control, globe: true),
            .init(243, "平铺下半部", 125, .control, globe: true),
            .init(244, "平铺左上角四分之一"),
            .init(245, "平铺右上角四分之一"),
            .init(246, "平铺左下角四分之一"),
            .init(247, "平铺右下角四分之一"),
            .init(248, "左和右排列", 123, [.control, .shift], globe: true),
            .init(249, "右和左排列", 124, [.control, .shift], globe: true),
            .init(250, "上和下排列", 126, [.control, .shift], globe: true),
            .init(251, "下和上排列", 125, [.control, .shift], globe: true),
            .init(256, "四分排列"),
            .init(257, "全屏幕平铺到左侧"),
            .init(258, "全屏幕平铺到右侧"),
        ]),
        ("键盘", [
            .init(13, "更改Tab键移动焦点的方式", 98, .control),
            .init(12, "打开或关闭键盘访问", 122, .control),
            .init(7, "将焦点移到菜单栏", 120, .control),
            .init(8, "将焦点移到程序坞", 99, .control),
            .init(9, "将焦点移到活跃窗口或下一个窗口", 118, .control),
            .init(10, "将焦点移到窗口工具栏", 96, .control),
            .init(11, "将焦点移到浮动窗口", 97, .control),
            .init(27, "将焦点移到下一个窗口", 50, .command),
            .init(57, "将焦点移到状态菜单", 100, .control),
            .init(159, "显示关联菜单", 36, .control),
            .init(156, "显示/隐藏手写输入", 49, [.control, .shift]),
        ]),
        ("输入法", [
            .init(60, "选择上一个输入法", 49, .control),
            .init(61, "选择“输入法”菜单中的下一个输入法", 49, [.control, .option]),
        ]),
        ("截屏", [
            .init(28, "将屏幕图片保存为文件", 20, [.shift, .command]),
            .init(29, "将屏幕图片复制到剪贴板", 20, [.control, .shift, .command]),
            .init(30, "将所选区域的图片保存为文件", 21, [.shift, .command]),
            .init(31, "将所选区域的图片复制到剪贴板", 21, [.control, .shift, .command]),
            .init(184, "截屏和录制选项", 23, [.shift, .command]),
            .init(261, "问问Siri有关所选区域的信息", 22, [.shift, .command]),
            .init(263, "问问Siri有关活跃窗口的信息", 49, [.shift, .command]),
            .init(181, "将触控栏的图片保存为文件", 26, [.shift, .command]),
            .init(182, "将触控栏的图片复制到剪贴板", 26, [.control, .shift, .command]),
        ]),
        ("演讲者前置", [
            .init(224, "打开或关闭演讲者前置（小）"),
            .init(223, "打开或关闭演讲者前置（大）"),
        ]),
        ("聚焦", [
            .init(64, "显示“聚焦”搜索", 49, .command),
            .init(65, "显示“访达”搜索窗口", 49, [.option, .command]),
            .init(160, "显示App"),
        ]),
        ("无障碍", [
            .init(25, "增强对比度", 47, [.control, .option, .command], off: true),
            .init(26, "降低对比度", 43, [.control, .option, .command], off: true),
            .init(21, "反转颜色", 28, [.control, .option, .command], off: true),
            .init(215, "打开或关闭实时字幕"),
            .init(217, "打开或关闭键入以说话"),
            .init(219, "打开或关闭在屏幕上保留"),
            .init(218, "在转写电脑音频和麦克风之间切换"),
            .init(216, "暂停或继续转写文本"),
            .init(225, "打开或关闭实时语音"),
            .init(226, "开关可见性"),
            .init(227, "暂停或恢复语音"),
            .init(228, "取消语音"),
            .init(229, "隐藏或显示短语"),
            .init(162, "显示无障碍控制", 96, [.option, .command]),
            .init(231, "打开或关闭朗读指针下方的项目"),
            .init(230, "打开或关闭朗读所选内容"),
            .init(232, "打开或关闭键入反馈"),
            .init(59, "打开或关闭旁白", 96, .command),
            .init(15, "打开或关闭缩放", 28, [.option, .command], off: true),
            .init(23, "打开或关闭平滑图像", 42, [.option, .command], off: true),
            .init(19, "缩小", 27, [.option, .command], off: true),
            .init(17, "放大", 24, [.option, .command], off: true),
            .init(179, "打开或关闭焦点跟随"),
        ]),
        ("App 快捷键", [
            .init(98, "显示帮助菜单", 44, [.shift, .command]),
        ]),
    ]
}
