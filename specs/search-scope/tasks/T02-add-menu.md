# T02 设置里的「添加目录」改成菜单

指派：sonnet　　依赖：T01

背景：设置里加目录时直接列出现成的位置，网盘不用自己去找。

范围：

- 要改：`Index/Settings/AddFolderSheet.swift`、`Index/Settings/FoldersModel.swift`；`Tests/SearchIndexTests/SettingsTests.swift` 与同目录的出图测试；`Index/Localizable.xcstrings`。
- 不许碰：`Files/`、`FoldersSection.swift`、`Core/Contracts`。
- 参照：带「其他…」命令的菜单照 `Files/Settings/FilesSection.swift` 里终端应用的 `ChoiceMenu`；`FoldersModel` 里要换掉的外界照 `volumes`、`openSettings` 由构造参数传入。

要点：

- 规格第 3 节。位置的次序与名称用 T01 那一份，不另写。
- 打开面板时才去问有哪些位置；问的时候不占主线程，不答复的不挡别的，菜单随时能点「其他…」。
- 从菜单选的，存下的名称用 `FolderNames.savedTitle(of:)`；从窗口选的照旧。

完成标准：

- [ ] `swift test --package-path Packages/Toolkit --filter '^(SearchIndexTests|ContractsTests)\.'` 通过
- [ ] 有测试：菜单的内容与次序；加过的不列；一项都没有时直接弹窗口；选了再取消什么都不留；选个人文件夹存下的名称不是用户名
- [ ] 离屏图：没选、选了网盘、名称很长，中英文、浅深色
