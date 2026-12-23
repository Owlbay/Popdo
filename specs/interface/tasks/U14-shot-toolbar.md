# U14 截图工具栏

指派：opus　　依赖：U02、U03、U04、U13

背景：选定区域后出现的那条工具栏，改成只有图标、按「标注｜钉住、更多｜取消、复制」排列；失败时工具栏不再被提示替换掉，用户还能换别的动作。依赖 U04 只是因为都改 `AppTests/ShotTests.swift`，排在它后面。

## 范围

要改的文件：`Packages/Toolkit/Sources/Plugins/Capture/Shot/Shot.swift`、`ShotToolbar.swift`、`ShotComponent.swift`（只追加一行：选区的固定键「保存 ⌘S」，插在「复制」后面，这样固定按键页的次序与画板 BaseKeysFixed 相同；不改 U02 改过的行）；`Packages/Toolkit/Sources/Services/Selection/OverlayView.swift`（只为把 ⌘S 交给工具栏，若现有的转发办法够用就不动）；`Packages/Toolkit/Tests/CaptureShotTests/`、`CaptureFlowTests/CaptureFlowTests.swift`；`AppTests/ShotTests.swift`。

不许碰：`Plugins/Capture/Editor`、`Plugins/Capture/Pin`（它们的动作通过清单声明进工具栏，不在这里写死）；`Selection` 的其余文件；`App/`。

可参照：现有的排列与收起 `ShotToolbar.swift:89-116`；状态文字 `Shot.swift:77`、`:91`、`:189`；原因文案 `Shot.swift:220-225`；文件名 `Shot.swift:209-214`。

## 照哪些画板

Capture、CaptureDark、LongShotMore、LongShotMoreDark、States、LongStates。

## 要点

- 见规格「10 截图」的「工具栏」。
- 分组靠 U02 加的 `Placement` 分组字段，工具栏不认动作 ID。某组为空不画分隔线。
- 每个按钮都有旁白名和悬停提示（名称加按键，如「画笔（P）」）。U13 的报告若说悬停提示出不来，就在这里自画名称小牌。
- 「更多」菜单：收起的按钮｜一排图标（`NSMenu` 的 palette 样式）｜保存… ⌘S｜交接动作｜3 秒后重拍、5 秒后重拍。交接动作那一段现在是空的（长截图、录屏、录动图还没交付），空了不画分隔线；按清单声明生成，以后的卡不用改工具栏。
- ⌘S：菜单没打开时也有效；未选定时不起作用。
- 状态浮条三种：进行中（替换工具栏内容）、失败（工具栏保留，浮条在下方 10 点，「重试」，× 只收浮条）、重复触发（「先完成这次截图」，不是失败样式）。
- `Shot.swift:220` 里的「插件中心」「没有启用」等旧词按规格「2 用词对照表」改。
- 选区首层的工具仍是 画笔、荧光笔、马赛克、遮挡。

## 要改的现有测试

- 包：`CaptureShotTests/ToolbarTests.swift`（次序、收起、更多菜单）；`ShotTests.swift` 里断言「复制 ↩」「取消 esc」「保存 PNG…」「N 秒后重新截图」「正在处理」「没有完成」的用例；`CaptureFlowTests/CaptureFlowTests.swift`（首层工具）。
- 应用：`AppTests/ShotTests.swift` `:135` `鼠标点取消与点复制都有效`、`:148` `键盘打开更多菜单_…`、`:168` `保存到不能写的位置_…`（失败后工具栏还在）、`:185`。
- 新增用例见规格 B19。

## 完成标准

- [ ] `cd Packages/Toolkit && swift test` 全部通过。
- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过。
- [ ] `grep -n "插件中心\|启用\|重新截图\|esc\b" Packages/Toolkit/Sources/Plugins/Capture/Shot/*.swift` 无输出。
