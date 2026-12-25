# E09 看所在的文件夹

指派：sonnet　　依赖：E08

背景：从搜到的一个文件，没法在面板里转到它那一层；不在浏览时按 ⌘↑ 只响一声。

范围：

- 要改：`Plugins/Search/Files/{FileActions,FileRows,FileSource}.swift`；`App/Shell/Search/SearchModel.swift` 的 `rewrite`；对应测试。
- 不许碰：`Core/Contracts`、`Index`。

要点：

- 每个文件、文件夹行填 `container`；已在最外层的不填。
- 动作「看所在的文件夹」用 `.rewrite` 换成 `container`。没在浏览时带键 ⌘↑，按键由动作自己接住，不改 `leaveFolder`。
- **正在浏览时 ⌘↑ 一律是回上一级**（前一份规格第 2 节）。面板先问选中行的动作、再轮到回上一级，所以这时动作绝不能带键。更深处的行照列、不带键；就在这一层的不列。
- `rewrite` 去的正是选中行的 `container` 时，进去以后选中原来那一项。要等那一层列出来才选；用户先动了就不抢。
- Esc 回到原来的搜索、类别与选中，用现有的记录。
- ⇧Tab 仍只在浏览时有效。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(SearchFilesTests|SearchFlowTests)\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/搜索规则 -only-testing:AppTests/搜索面板的按键` 通过
- [ ] 浏览中选中更深处的文件，按 ⌘↑，去的是上一级
- [ ] 搜到更深处的文件、按 ⌘↑、再按 Esc，三步各核对一次选中的是谁
