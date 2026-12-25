# C03 面板分页

指派：opus　　依赖：C02

背景：面板现在一次取全部行（规格第 6 节「面板分页」）。

范围：

- 要改：`Panel/HistoryPanelModel.swift`、`Panel/HistoryPanelView.swift`、`HistoryComponent.swift` 的 `rows`（保留能取全部的旧写法，应用测试 `CaptureHistoryTests` 在用）；`PanelTests.swift`、`PanelKeysTests.swift`、`LayoutTests.swift`。
- 不许碰：存储、设置区。面板的样子、按键、文字一点不变。

要点：

- 每页 200 行。滚到接近末尾、↓ 走到末尾都接着取；取的时候不显示转圈，不挡按键。
- 有变化时重取的范围不少于已显示的，按编号保住选中与它在屏幕上的位置；选中的被删了，照旧选补上来的那一行。
- 换词、换筛选回到第一页，迟到的旧页不并进来。
- 关面板放掉全部行与没回来的请求。

完成标准：

- [ ] 规格 U08 中面板那一半的测试通过，现有「面板」套件的断言一条不少
- [ ] `pkgtest.sh <目录> --filter '^ClipboardHistoryComponentTests\.'` 、应用测试「截图进历史」通过；「剪贴板历史接入」（要屏幕）由主会话补跑
