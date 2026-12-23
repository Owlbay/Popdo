# U17 贴图与鼠标穿透

指派：opus　　依赖：U02、U03、U04

背景：贴图加一条悬停工具条、一个不透明度滑杆，以及本轮唯一的新功能：鼠标穿透（贴图留在眼前，但点击落到后面的窗口）。穿透后贴图点不到了，所以恢复的路必须有好几条。

## 范围

要改的文件：`Packages/Toolkit/Sources/Plugins/Capture/Pin/` 下全部文件（`PinComponent.swift`、`PinBoard.swift`、`PinPanel.swift`、`PinLayout.swift`、`TextPage.swift`，可新增文件）；`PinComponent.swift` 的清单只追加一个动作「取消鼠标穿透」，不改 U02 改过的行；`Packages/Toolkit/Tests/CapturePinTests/`；`AppTests/PinTests.swift`。

不许碰：`App/Shell/StatusMenu.swift`（菜单栏那一行由 U04 按 `holdings` 生成，本卡只负责报上「取消穿透」这一条）；`Plugins/Capture/Editor`、`Shot`；`Services/StillCapture`（截图按进程排除本应用窗口，不为子窗口改它）；契约。

可参照：现有菜单 `PinComponent.swift:222-267`；让层 `PinComponent.swift:198-208`；浮条用 `Look`；U02 写好的「显示隐藏的贴图」那条 `holdings`。

## 照哪些画板

Pins、LongPinMenu、LongPinMenuDark、LongPinOpacity、LongPinThrough、LongPinHidden。

## 要点

- 见规格「12 贴图与鼠标穿透」，四条恢复路径都要交付。
- 工具条的内容与分隔照画板 Pins：不透明度｜最前的一个交接动作、复制、更多｜关闭。
- 未保存项（`PinComponent.swift:315-323`）填上 U02 加的三项：说明、缩略图、保存后的位置。现在 `PinComponent.swift:312` 把 `files.save` 的返回值丢掉了（`_ =`），改成记在这张贴图上，位置闭包读它。
- 工具条、调节条、穿透的虚线框与按钮都在子窗口里：不继承贴图的透明度，不能是 `PinPanel` 类型（各处按类型数窗口）。全组件共用一扇工具条窗口。
- 穿透：贴图窗口 `ignoresMouseEvents = true`；按钮所在的子窗口不穿透。每张各记各的，不落盘；隐藏、锁屏后保留。
- 新动作「取消鼠标穿透」：可搜索、可绑键，恢复全部；没有穿透的贴图时不可用。`holdings` 多报一条「取消穿透」加张数。
- 右键菜单的新次序见规格；放大、缩小改成隐藏菜单项，⌘+ ⌘- ⌘= 照常有效。
- 不透明度 20–100%，拖动即时生效；复制和保存仍是原图像素。
- 双语文字贴图上下排列；圆角 8 只影响显示。
- 拉幕布（截图前收起贴图）时子窗口一起收，不能让截图多等。关闭贴图后子窗口都关。
- Esc 仍是交还键盘，⌘W 才关闭。

## 要改的现有测试

- 包：`CapturePinTests/PinTests.swift` 里断言菜单项、不透明度档位（100/80/60/40/20）、关闭按钮位置、贴图名称的用例；`LayoutTests.swift` 里双语排版的用例。
- 应用：`AppTests/PinTests.swift` 套件名「图钉接入」改「贴图接入」；`:111`、`:127`、`:167`、`:222` `菜单栏可恢复_…`（补穿透的一行）、`:265`、`:286`、`:300`。
- 新增用例见规格 B21，另加：未保存项带说明和缩略图，保存成功后位置闭包返回存到的地方、保存前返回空。

## 完成标准

- [ ] `cd Packages/Toolkit && swift test` 全部通过。
- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过。
- [ ] `grep -rn "图钉" Packages/Toolkit/Sources/Plugins/Capture/Pin` 只剩搜索别名。
- [ ] 报告里写明：子窗口跟随拖动、悬停提示是否实测。
