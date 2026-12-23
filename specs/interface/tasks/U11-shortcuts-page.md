# U11 快捷键页与固定按键页

指派：opus　　依赖：U02、U03、U04

背景：快捷键页现在按功能分组、每行两行字、带一排操作说明。改成设计稿的样子：按类别分组、每行只有名称和键帽、出错时一个短语。页面仍挂在现在的设置窗里，U12 换窗时原样搬过去。

## 范围

要改的文件：`App/ShortcutSettings/ShortcutModel.swift`、`ShortcutsPage.swift`、`ShortcutSearchField.swift`、`KeyCapture.swift`；`App/Shell/KeyComboText.swift`（第 28 行附近：Return 显示 ⏎，Escape 显示 Esc）；`AppTests/ShortcutTests.swift`。

不许碰：`Packages/Toolkit/Sources/Core/Hotkeys`（注册与冲突判断不变）；`App/PluginCenter/`；`App/Shell/Settings/`；`App/Composition/`（页面的 ID `shortcuts` 不变，标题由 `Composition.swift:107` 给，那一行归 U12）。`ShortcutModel` 里 `openPlugins`（第 68 行）保留，「去开启」先调它。

可参照：类别映射 `App/Shell/Categories.swift`（U04 建的）；键帽 `Look`；批量恢复的现有流程 `ShortcutModel.swift:285-304`。

## 照哪些画板

BaseKeysConflict、BaseKeysConflictDark、BaseKeysMore、BaseKeysReset、BaseKeysFixed、BaseKeysStates；SettingsKeys、SettingsKeysDark 只取行与键帽。

## 要点

- 全部规则、状态表、固定按键表见规格「8 快捷键页」。
- 现有 14 个可改绑动作一个不少。
- 分组按类别显示，恢复默认仍按功能，两份数据分开。
- 失败文案改短的地方：`ShortcutModel.swift:318-333`。界面名：`:335-343`（「标注画布」改「编辑」，「MacToolkit 窗口」改「设置与编辑窗口」）。
- 录入失败后红框保持到重新录入、换行、Esc 或离开本页；原绑定始终不变，旁白念出原键仍在。
- 固定按键页只列契约标为列出的；同界面同名的并成一行；没列出的仍拦全局绑定，提示里点名界面。
- 键帽做成可单独使用的控件（显示、点了弹菜单、「+」、行内录入），U08 和 U20 要拿去用。控件只把录到的组合交给调用方，不直接调 `hotkeys.bind`（现在一松手就绑定，`ShortcutModel.swift:253-255`）。快捷键页和功能页的调用方照旧立即绑定；U20 的调用方先记草稿。测试：控件录到组合后，调用方不绑定时 `hotkeys.bindings` 和注册都不变。
- 查找认动作名、别名、功能名和文字形式的按键：输入功能名能列出它的全部动作。
- 固定按键页的行次序照清单里声明的次序（截图选区：复制、保存、从中央开始、换屏、移动 1 像素、取消）。
- 页面不自己停止 `ShortcutModel`；离开本页只取消正在进行的录入。谁来启停由 U12 定，本卡保持现有的启停不变。
- 建议键提示条本卡保留（`previewSuggestions`，`ShortcutModel.swift:285`），U12 去掉。
- 查找只认文字形式的组合；⎋ ↩ 仍查得到。

## 要改的现有测试

`AppTests/ShortcutTests.swift` 套件「快捷键设置」：`:83` `hints` 辅助；`:148` `改绑失败时如实说明原键现在怎样`；`:165`；`:193`、`:216`（`:225`）、`:233`、`:247`；`:267` `只用键盘_选中_回车录入_删除清除_CmdF查找`；`:281`、`:298`；`:351` `按插件恢复默认_一项冲突只留那一项`（`:361`）；`:369`、`:378`；`:392` `固定键只读列出_不能绑成全局键_失效记录可清除`；`:402`。`:314`（建议键提示条）和 `:176`、`:410`（与设置窗有关）本卡保持通过，不改写。`:326` 逐字断言了两句要改短的失败文案（第 330 行）：只许改这两句文案的断言，流程断言不动。新增用例见规格 B15、B16。

## 完成标准

- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过。
- [ ] `cd Packages/Toolkit && swift test` 全部通过。
- [ ] `grep -n "MacToolkit\|插件中心\|标注画布\|前往启用" App/ShortcutSettings/*.swift` 无输出（`openPlugins` 这个标识符除外；建议键提示条里的「还没启用」随提示条由 U12 去掉）。
