# F02 外观基础件与不上屏排版

归属：框架　　指派：sonnet　　依赖：无

照哪些画板：MicStates、RecBar、WinPanel、ClipPanel 的面板外形；BaseFolderStates 的状态标记；BaseSettingsSearch 的组标题右侧加号

另注：`Look` 只用系统框架。本卡的测试一律不显示窗口。

背景：听写的收音浮条、录制条、窗口布局面板、历史面板、「全部快捷键」面板各自要一个不激活的浮动面板；识字、录制、窗口、剪贴板各自要一条「图标加一句话加按钮」的状态条。统一放进 `Look`（[框架扩展设计](../design/framework.md) E12）。

范围：`Sources/Shared/Look/` 的新文件 `FloatingPanel.swift`、`StatusStrip.swift`、`SettingsEnvironment.swift`（`ShortcutCap`、`TriggerPicker`），以及 `Settings.swift` 的增补；`Sources/TestSupport/Offscreen.swift`；`Tests/LookTests/`。只改本卡负责的功能和登记，不改其他插件或组件的内部实现或放宽验收条件。参照[任务索引](README.md)。

需求范围：界面规格第 3、6、7 节的共用外观；KEY-04、CTL-06 的面板部分。

完成标准（[功能需求文档](../spec.md) A30）

- [ ] `FloatingPanel`：默认不激活本应用、不成为键盘窗口、不进截图与录屏；`takesKeyboard` 为真时能收键盘而仍不激活；`closesOnEscape`、`closesOnResign` 各自生效；两种摆放（贴目标外侧下缘且放不下贴内侧、与搜索面板同规则）是纯函数，有数值表测试；`place(below:)` 的矩形是 CG 全局坐标（左上为原点），数值表里有副屏在主屏上方与左侧的例子。
- [ ] `StatusStrip`：转圈、进度条、警告、完成四种开头之一，一句话，一句次要文字，至多三个按钮；内容可原地更新；减少透明度与增强对比度时改实底；按钮有旁白名。
- [ ] `ShortcutCap(action:)` 经环境值向宿主取键帽控件，没有提供者时显示空键帽；`TriggerPicker(action:)` 经同一个环境值取「按住 / 按一下」的选择控件，没有提供者时不显示；环境值 `revealAnchor` 可读。提供者由 F06 给。
- [ ] `CardGroup` 多一个标题行右侧位、新增 `StatusMark`（正常、警告、错误、进行中），现有调用处不改。
- [ ] `Offscreen.host(_:)` 把视图放进从不显示的窗口里完成排版，可按辅助功能标识找到控件；用它的测试期间屏幕上没有新窗口（断言 `NSApp.windows` 里没有可见的新增窗口）。
- [ ] `Look` 仍不导入本仓库任何目标；`DependencyTests` 通过。
- [ ] 本卡测试和宿主构建通过，记录系统版本、开关、权限、真实验证与未测范围。
