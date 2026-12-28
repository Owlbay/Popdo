# T02 剪贴板历史加右键菜单

指派：sonnet　　依赖：无

背景：历史面板的动作只能从 ⌘K 打开，右键没有反应。照规格第 3 节。

范围：

- 要改：`Packages/Toolkit/Sources/Plugins/Clipboard/History/Panel/` 里的 `HistoryPanelView.swift`、`HistoryPanelModel.swift`，需要时 `HistoryPanel.swift`；测试 `Tests/ClipboardHistoryComponentTests/PanelTests.swift`、`PanelKeysTests.swift`。
- 不许碰：`actions` 的内容与次序、`Keys`、`Store`、`Recorder`。
- 可参照：⌘K 浮层 `HistoryActionRow`；贴图的 `menu(for:)`。

要点：

- 菜单从 `actions` 生成，不另列一份。`isApart` 画分隔线，`isDestructive` 画红字。
- 展开前照 `toggleActions()` 的办法现取图片动作。
- 用 SwiftUI 的 `.keyboardShortcut` 写键时，先确认平时按 ⌘⌫、⏎ 不会多执行一次：删除撤不回。会的话改用 `NSMenu`。
- 菜单开着时面板不收起。

完成标准：

- [ ] 测试：菜单的标题、次序、键与 `actions` 逐项相同；右键另一行后动作对着那一行；正在查找时没有菜单；菜单关着时按一次 ⌘⌫ 只删一条
- [ ] `swift test --filter '^(ClipboardHistoryComponentTests|ContractsTests)\.'` 通过
