# U29 编辑窗口顶栏全部摆出来

指派：opus　　依赖：U16

背景：同 U28，规格决策 52。截图后点任何一个标注工具都会到这扇窗口。

## 范围

要改：`Packages/Toolkit/Sources/Plugins/Capture/Editor/{Document,EditorBars,EditorWindow}.swift`；`Tests/CaptureEditorTests`、`Tests/EditorOffscreenTests` 与 `AppTests` 里受影响的编辑用例；编辑的画板 `docs/design/ui2.py`、`docs/design/f_long.py`（只动编辑那几块，截图那几块归 U28）、`docs/design/boards.md`、`docs/design/copy-audit.json`。
不许碰：`Plugins/Capture/Shot`（U28 同时在改）、契约。

## 要点

- 照规格第 11 节「窗口」。`Tool.primary`、`Tool.more` 决定选区上各动作的 `placement`，次序是对的，不改。
- 直线、椭圆进工具排；「保存…」成为顶栏上的图标按钮，悬停提示带 ⌘S，裁剪中停用；交接动作不分层都摆出来。
- 「更多」菜单只剩复制并关闭｜选图片、打开剪贴板图片｜录制一组，加上窄窗口收起的。
- 默认宽由按钮实际宽度算出来，不写死；屏幕容不下时以屏幕为限。小图对准原屏幕位置的规则不放宽。长图概览占的宽度照旧另加。
- 已经打开的窗口由窄拉宽、由宽拉窄都要对。

## 完成标准

- [ ] 默认宽的窗口里 12 个工具、撤销重做、识字、翻译、钉住、保存都在外面；报告写明默认宽是多少
- [ ] 宽 600 时次序正确地收起，菜单里一项不少，⌘S 仍有效
- [ ] `CaptureEditorTests`、`EditorOffscreenTests`、`CaptureFlowTests`、`ContractsTests` 通过；应用测试里要屏幕的写明没跑
- [ ] 离屏出图，浅色深色各一张，与更新后的画板 Editor、EditorDark 逐处一致
