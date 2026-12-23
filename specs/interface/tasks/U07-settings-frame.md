# U07 设置窗口框架（先不接入）

指派：opus　　依赖：U03

背景：设置要从「三页并列」改成「左侧栏上段是通用页、下段每个功能一页」。这张卡只做新窗口的框架：侧栏、查找、筛选、页面切换。先不替换现在的设置窗，用测试单独验证，接入归 U12。

## 范围

要改的文件：
- 新建 `App/Settings/`（窗口、侧栏模型、侧栏视图）。旧设置窗在 U12 之前一直并存，同一个模块里类型或文件重名会编译失败。所以新类型和文件固定叫：`TapSettingsWindow`（`TapSettingsWindow.swift`）、`SidebarEntry`（一页的描述）、`SidebarModel`、`SidebarView`。不要用 `SettingsWindow`、`SettingsPage`、`SettingsModel`、`SettingsView` 这四个已有的名字。U12 删掉旧窗后不改名。
- 新建 `AppTests/SettingsFrameTests.swift`，套件「设置框架」。

不许碰：`App/Shell/Settings/SettingsWindow.swift`、`WelcomePage.swift`、`App/Composition/`、`App/Shell/AppDelegate.swift`、`App/PluginCenter/`、`App/ShortcutSettings/`、`Packages/`。

可参照：现有窗口的建法 `App/Shell/Settings/SettingsWindow.swift:47-69`；自建查找框 `App/PluginCenter/PluginCenterPage.swift:112-122`；筛选的数据 `App/PluginCenter/PluginCenterModel.swift:72-75`。

## 照哪些画板

SettingsShot、SettingsShotDark（只看侧栏和窗口）、BaseFilter、BaseFilterDark、BaseFilterMenu、BaseFilterFind。

## 要点

- 尺寸见规格「4 外观常量」，行为见「7.1 侧栏」。
- 页面由外面给：每页有 ID、标题、图标、属于上段还是下段、是否灰显、是否需要处理、内容视图。框架不认识具体页面。没给的页不出现。
- 支持「临时出现的页」：平时不在侧栏，打开时出现并选中，关窗后消失（「功能」总页要用）。
- 查找的数据也由外面给（功能、组件、动作三层的名称与别名，以及命中后要打开的页和要标出的行）。匹配用现有的 `CommandSearch`。
- 筛选的四个计数由外面给，按功能计；筛选项叫 全部、已开启、运行中、需要处理。
- 查找命中动作时标出那一行，命中组件时标出整个组件块（组件行连同它的动作行）；要标哪一块由外面给。
- 窗口的自动保存名用新的，不沿用 `settings`。
- 全键盘可用；灰显和三角都有旁白文字。

## 要改的现有测试

无。新增「设置框架」套件，用假页面验证，内容见规格 B11。

## 完成标准

- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过，含「设置框架」。
- [ ] `cd Packages/Toolkit && swift test` 全部通过。
- [ ] `git diff --stat` 里没有已有文件的改动。
