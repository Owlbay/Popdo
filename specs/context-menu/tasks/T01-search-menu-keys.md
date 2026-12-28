# T01 搜索右键写出快捷键

指派：opus　　依赖：`feat/search-modes` 合入

背景：搜索结果行的右键菜单与 ⌘K 是同一份动作，却没写键，用户不知道「复制路径」能按 ⌥⌘C。照规格第 2 节。

范围：

- 要改：`App/Shell/Search/SearchView.swift`（`SearchRow` 的 `.contextMenu`）；`SearchModel.swift` 只加「这个动作在列表里按得动的键」这一处判断，与 `action(for:)` 共用同一条规则，不写两遍；需要先选中行时改 `SearchPanel.swift`；测试 `AppTests/SearchActionTests.swift`、`SearchSourceTests.swift`。
- 不许碰：`FileActions.swift` 里的键与次序、`Core/Contracts`、`HotkeyCenter`。
- 可参照：贴图的右键菜单 `Capture/Pin/PinComponent.swift` 的 `menu(for:)`，它用 `NSMenu` 写键。

要点：

- 先验证规格开放问题 2，再决定用 SwiftUI 还是 `NSMenu`。结论写进汇报。
- 选中与出菜单的先后要可靠：动作取的是右键那一行的，不是原来选中那一行的。

完成标准：

- [ ] 测试覆盖规格第 2 节表里的每一行，以及「右键未选中的行」「菜单关着时按一次只执行一次」「输入框选中字时 ⌘C 复制字」
- [ ] `apptest -only-testing:AppTests/搜索面板的动作 -only-testing:AppTests/搜索面板的按键` 通过
