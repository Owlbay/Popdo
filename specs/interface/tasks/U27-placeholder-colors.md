# U27 查找框的占位字跟主题

归属：底座　　指派：opus　　依赖：U25

背景：[外观与主题](../theme.md) 第 2 节规定占位字用 `quiet`。还有三处用 `placeholderString`，出来的是系统占位色，换主题时不变。

## 范围

- `App/Shell/Search/SearchPanel.swift`、`App/ShortcutSettings/ShortcutSearchField.swift`、`Packages/Toolkit/Sources/Plugins/Clipboard/History/Panel/HistoryPanel.swift`：改用 `quiet` 的带属性占位字，写法照 `App/Settings/SidebarView.swift` 与 `Plugins/Shortcuts/Map/MapPanel.swift`。四处以上写法相同时在 Look 收成一处，原来两处一并换过去。
- 搜索面板的占位字会随内容换，换了以后仍要是 `quiet`；字号、位置、旁白念出的占位文字与现在一样。
- `ContractsTests/ColorNamesTests.swift`：拦住再写 `placeholderString =`。
- `specs/interface/theme.md` 第 4 节：固定色的五类例外里，「标记」一类补一句：衬在固定色或进度条上的白图标、白圆钮也算。

## 完成标准

- [ ] 三处在三套主题、浅深下占位字都是该主题的 `quiet`，离屏取色有断言。
- [ ] 读占位字的现有测试改读法、不改核对的内容。
