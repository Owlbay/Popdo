# K08 面板外壳

由 [F02](../../native-toolkit/tasks/F02-look.md) 完成，代码已写好：`Packages/Toolkit/Sources/Shared/Look/FloatingPanel.swift`。外壳默认值与搜索面板不同的几处，由 [K09](K09-shortcuts-map.md) 在自己的子类里设。本卡不单独派。

对照（按写好的代码逐条看过）：

| 原来要求 | 归谁 | 说明 |
|---|---|---|
| 不激活本应用；能成为键盘窗口，不成为主窗口；层级同搜索面板 | F02 | `Style.takesKeyboard` |
| 失去键盘就收起，可以关掉 | F02 | `Style.closesOnResign` |
| 位置规则与搜索面板一致，最大高度由调用方给 | F02 | `placeAsPanel(tallest:)`，算式与 `SearchPanel.place()` 相同 |
| Esc 交给调用方决定 | F02 | `closesOnEscape` 为假时外壳不处理 |
| `Look` 只用系统框架，不出现激活调用；测试不显示窗口 | F02 | |
| 高度由调用方告知，外壳不反推 | K09 | 外壳是照内容尺寸定大小的。K09 给内容写死宽高，效果相同 |
| 响应 ⌘W | K09 | 外壳没有标题栏，系统的「关闭」对它不起作用 |
| 跟到当前桌面，与搜索面板一样 | K09 | 外壳是出现在所有桌面，搜索面板是移到当前桌面，由子类改 `collectionBehavior` |
| 圆角 16；与搜索面板一样进得了截图 | K09 | 外壳默认圆角 14，并且不进截图 |
