# T03 模式放进输入行

指派：sonnet　　依赖：T02

背景：照用户的参考图，模式放在输入框左边，不再单独占一行。

范围：

- 要改：`App/Shell/Search/SearchView.swift`（`InputRow`、`SearchLayout`）；`Packages/Toolkit/Sources/Shared/Look/SearchParts.swift` 的 `CategoryTabs`；`AppTests` 的「搜索面板」与 `LookTests`。
- 不许碰：`SearchModel.swift`、`SearchPanel.swift` 的按键部分。
- 参照：`InputRow` 现有的 `Give` 让位办法，`MenuTag` 的弹出样子。

要点：

- 照规格第 1 节。`CategoryTabs` 没有别处在用时，直接改它，不留两份；有别处在用就新写一个。
- 面板高度的计算（`header(of:)`、`maxHeight`、动作层的 `menuTop`）一起改。
- 输入框始终是同一个视图，不能因为模式收起、展开被拆掉重建：会丢焦点和正在组的词。
- 选中的模式加「已选中」的旁白特征；收起成一个时，念「模式，应用」。

完成标准：

- [ ] `cd Packages/Toolkit && swift test --filter '^LookTests\.'` 通过
- [ ] 应用测试 `-only-testing:AppTests/搜索面板 -only-testing:AppTests/搜索规则` 通过
- [ ] 真窗口截图：默认、五个全开（中、英文）、带两个标签、在文件夹里，浅色深色各一次；输入框都不少于 160 点
