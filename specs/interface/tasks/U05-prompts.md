# U05 提示、权限与失败文案

指派：sonnet　　依赖：U04

背景：提示窗继续用系统的，但标题、正文、按钮都要按设计稿改短，「好」改成「关闭」。改了按钮名以后 Esc 不再自动生效，要显式配上。

## 范围

要改的文件：
- `App/Shell/FailureNotice.swift`（`text(for:in:)` 第 7-19 行、标题第 23 行、按钮第 28-30 行、权限名第 41-50 行）；`show` 多收一个「打开功能管理」的闭包参数；同文件里加按动作 ID 查的失败标题表。
- `App/Composition/Composition.swift`：只改 `center.onFailure` 闭包（约第 65-68 行）里 `FailureNotice.show` 这一处调用，把 `shell.openPlugins` 传进去。这个文件的其余部分归 U12。
- `App/Shell/System/SystemPermissions.swift`（第 77-85 行 `explanation`）。
- `App/PluginCenter/PluginCenterDialogs.swift`：单项询问（建提示窗的第 43-50 行，和 `askUnsaved` 里判断结果的那段 `switch`，约第 24-29 行）、清除（52-63）、重置（65-74）、失败（75-79）的文案与按钮次序。多项总询问（第 33-42 行）本卡不动，归 U12。
- `App/Shell/AppDelegate.swift` 第 52、59、72 行的退出相关文案。
- `App/Shell/System/SystemImageFiles.swift`（第 18、26、56 行）、`SystemClipboard.swift`（第 27、38、56 行）、`ImageDecoding.swift`（第 17 行）。
- 受影响的测试。

不许碰：`App/Shell/StatusMenu.swift`、`App/Shell/Search/`、`App/Shell/Settings/`、`App/ShortcutSettings/`、`Packages/`（截图、编辑、贴图自己的文案归 U14、U16、U17）。磁盘满必须仍能由 `.failed(.diskFull, …)` 识别。

可参照：Esc 与 ⌘⌫ 的配法 `PluginCenterDialogs.swift:88-95`。

## 照哪些画板

Dialogs、DialogsDark、BaseDialogs、BaseQuit（只取单项询问与退出失败）。单项询问的标题用名称，与画板 Dialogs 的「保存这张贴图？」不同，以规格第 6 节为准。

## 要点

- 每种提示的标题、正文、按钮次序见规格「6 提示与询问」的表；失败原因的句式在表下。
- 权限提示分两种：没问过给「以后」「继续」；问过了给「以后」「打开系统设置」，正文多一句「在「录屏与系统录音」里打开。」，下面加一行示意（应用图标、「一下」、一个开着的开关，用 `NSAlert.accessoryView`，照画板 Dialogs 左上格）。不把「一下」写进「打开」后面。是否问过用 U02 加的接口。
- 「关闭」「取消」「以后」都要显式配 Esc。结果按按钮身份判断，不按第几个。
- 功能没开的失败提示：按钮是「取消」「去开启」（不写「关闭」）。点「去开启」调用 `show` 新收的那个闭包。`FailureNotice.show` 是静态函数，自己拿不到外壳，所以由 `Composition` 的 `center.onFailure` 把 `shell.openPlugins` 传进来。
- 失败标题按动作 ID 查表：五个截图动作「没截到图」，打开图片编辑、编辑剪贴板图片「没有打开」，从剪贴板钉住「没有钉住」，其余「没有完成」。截图动作的 `.stale` 正文写「显示器断开或屏幕已锁定」，其他动作写「内容或目标变了」。
- 单项询问改成「保存「〈名称〉」？」，按钮 不保存、取消、保存…。现在的代码把第一个按钮当保存、第二个当放弃；换了次序后必须改成按按钮身份判断，否则点「不保存」会去保存、点「取消」会丢内容。
- 重置的正文：「设置回到默认，它的窗口会关闭。快捷键不变。」
- 焦点归还的行为不变（`ActionFocus`、`FocusKeeper` 不动）。

## 要改的现有测试

- `AppTests/CommandTests.swift` 套件「授权提示」：`:159`–`:230` 各处点的按钮名；`:234` `说明里有权限名称_用途与下一步`（`:239` 的按钮数组）。套件「动作期间的焦点」：`:359` 的「好」。
- `AppTests/HostTests.swift`：`:129` `失败说明都有可读文字`、`:137` `失败提示可用回车关闭_焦点交还_取消不提示`、`:146` `去系统设置时不抢回焦点_选取消才交还`。
- `AppTests/PluginCenterTests.swift`：点「好」的 `:190`、`:289`、`:315`、`:343`、`:418`、`:431`；单项询问标题「要保存「稿」吗」或按钮「放弃」「保存」的 `:175`（只改按钮名「放弃」）、`:205`、`:214`、`:219`、`:223`、`:332`、`:403`、`:408`；清除与重置标题的 `:240`、`:308`、`:354`。只改标题与按钮名，不动流程。
- `AppTests/SystemServiceTests.swift` 里断言文件、剪贴板文案的地方。
- 新增：每种提示按 Esc 的结果；功能没开时是「取消」「去开启」，点「去开启」会调用传入的闭包；单项询问点「不保存」不会调用保存，点「取消」内容还在；失败标题表里有的和没有的各一条。

## 完成标准

- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过（规格 B09）。
- [ ] `cd Packages/Toolkit && swift test` 全部通过。
- [ ] `grep -rn '"好"\|拷贝\|MacToolkit' App/Shell/FailureNotice.swift App/Shell/System App/PluginCenter/PluginCenterDialogs.swift` 只剩 `.MacToolkit-` 临时文件名。
