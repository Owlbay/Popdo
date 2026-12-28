# P05 排在文件夹与文件前面

指派：opus　　依赖：P04；`feat/search-modes` 的 T02 已合入 `main`

背景：不归类的行现在垫底，文件晚到会把短语往下推。标题完全相同时还要排到应用前面，回车才可靠。

范围：

- 要改：`Core/Contracts/SearchSource.swift`（`SearchSourceDescriptor.leadsFiles`、`SearchResult` 第二行省略哪一头）；`App/Shell/Search/SearchView.swift` 只改第二行的省略；`App/Shell/Search/SearchModel.swift` 的分组与先后；`PhrasesComponent.swift` 的清单写上 `leadsFiles: true`、每行写上省略末尾；`PhraseSearch.swift` 的第二行不再截到 40 字，改成够占满一行的上限；`AppTests/{SearchTests,SearchSourceTests}.swift`；`ContractsTests` 补默认值。
- 不许碰：`App/Shell/Search/SearchPanel.swift`、别的来源、`Plugins/Search`。
- 参照：`SearchModel` 里 `isSite` 那一组怎样插在命令与应用后面。

要点：

- 照规格第 3 节「排在哪」「在哪些范围里出现」与第 6 节。面板不认 `phrases` 这个编号。
- 首个模式要问不归类的组件来源，写了字才问；别的模式不问。搜索模式合入后先看它是不是已经做到，做到了就只补测试。
- 交入的几行、算式、网址、「可能是」的位置都不变。
- 短语排到最前的例外只看级别 0；应用晚到、也是级别 0 时次序可以变，选中的不变。

完成标准：

- [ ] `cd Packages/Toolkit && swift test --filter '^(ContractsTests|PhrasesListTests)\.'` 通过
- [ ] 应用测试 `-only-testing:AppTests/搜索规则 -only-testing:AppTests/搜索分组 -only-testing:AppTests/搜索面板的按键 -only-testing:AppTests/组件的搜索来源 -only-testing:AppTests/搜索模式 -only-testing:AppTests/常用短语装配` 通过
- [ ] 离屏出图：中英文的长内容都从头显示、占满一行、末尾省略；文件的路径照旧省略开头
- [ ] 各有测试：文件晚到时短语不挪；级别 0 的例外与它不成立的两种情况；首个模式有、别的模式没有；在文件夹里没有；`leadsFiles` 为假的来源次序与改之前一样
