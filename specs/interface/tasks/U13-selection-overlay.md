# U13 选区层与倒计时

指派：opus　　依赖：U02、U03

背景：截图时盖在屏幕上的那一层（压暗、选区框、角标、尺寸标签、放大镜、窗口框、名称牌、顶部提示、倒计时）要照设计稿重画。最要紧的一条：界面不能盖住要截的像素。

## 范围

要改的文件：`Packages/Toolkit/Sources/Services/Selection/` 下的 `ActiveSelection.swift`、`OverlayParts.swift`、`OverlayView.swift`、`OverlayPanel.swift`、`CountdownPanel.swift`、`Geometry.swift`；`Packages/Toolkit/Tests/SelectionTests/`；`AppTests/SelectionTests.swift`。

不许碰：`Selection.swift`、`SelectionCenter.swift` 的对外接口；`Services/StillCapture`；`Plugins/Capture/Shot`（工具栏里的按钮归 U14；本卡只管底板、位置、焦点框）；`App/`。

可参照：现有的各部件 `OverlayParts.swift`（`Canvas` 第 5 行、`Badge` 第 101 行、`Loupe` 第 118 行、`ToolbarContainer` 第 152 行）；提示文案 `ActiveSelection.swift:30-46`；浮条底板用 `Look`。

## 照哪些画板

CaptureStart、Capture、CaptureDark、LongShotWindow、LongShotScreen、LongStates（截图的几格）、States（倒计时一格）。

## 要点

- 全部尺寸、颜色、原文见规格「10 截图」的「选区层」。
- 角标画在选区外侧，内缘与选区齐平；贴屏幕边才向内收。`AppTests/SelectionTests.swift:100` `画面上亮着的区域正是选区` 里第 115 行的像素检查不许放宽。
- 工具栏底板离选区的距离由 `Geometry.swift:74` 的 `gap = 10` 改为 14，并左对齐选区；离屏幕边仍留 10。全屏模式：水平居中，离屏幕底边 18 点（画板 LongShotScreen）。
- 放大镜 11 × 9 格每格 12 点；光标换系统十字。
- 窗口模式：指向的窗口不压暗；名称牌的三种位置。全屏模式：「改截这块」按钮只在多屏时有。
- 窗口关闭后自动回到选择，提示「窗口已关闭　点按窗口重选」，不弹窗。显示器断开的行为不变（仍抛 `.stale`，提示文字归 U05）。
- 面板打开 `allowsToolTipsWhenApplicationIsInactive`，供 U14 的按钮显示悬停提示。
- 倒计时胶囊与旁白见规格。
- 按键处理不变（`OverlayView.swift`：Esc、⏎、空格、Tab、方向键）。⌘S 归 U14。

## 要改的现有测试

- 包：`SelectionTests/SelectionTests.swift` 里断言提示文字、尺寸标签（「像素」）、倒计时文字的用例；`GeometryTests.swift` 里与 `gap`、工具栏位置有关的用例。
- 应用：`AppTests/SelectionTests.swift` `:100`（补「最左一列离角 10 点处仍是原像素」）、`:133`。
- 新增用例见规格 B18。

## 完成标准

- [ ] `cd Packages/Toolkit && swift test` 全部通过。
- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过。
- [ ] 报告里写明：悬停提示在选区面板上是否实测出得来（没法实测就写没测，U14 据此决定要不要自画名称牌）。
