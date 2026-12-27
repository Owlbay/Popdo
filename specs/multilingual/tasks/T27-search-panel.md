# T27 搜索面板、宿主命令、交入

指派：opus　　依赖：T04、T07、T09（同一份 `Look` 的翻译表）、T26

范围：`App/Shell/Search`、`App/Shell/HostComponent.swift`、`App/ContentIntake`、`App/FavoriteCommands`、`Look/SearchParts.swift`，合入前数过 132 处，合入后重数。

先拆逻辑，**单独一个提交**：

- `SearchModel.swift` 里中文 `rawValue`、从标题截掉「到…」再拼「正在…」、「N 多项」「至少 N 项」的拼法（分支自己改过的就跳过）。
- 按标题相同去重（`FeatureSource.swift:48、52`）、判断重名：改按编号。

再照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- 宿主命令用 `name`、`synonyms`：`settings`、`quit`、`search` 要能搜到。「插件中心」「图钉」两个旧叫法只留在中文别名里，不进英文。
- 按插件名找也认另一种语言：`CommandSource.swift` 给 `CommandSearch.ranked` 的插件名、`FeatureSource.swift` 的 `names`（T07 只改了插件头和侧栏）。
- `SearchView.swift:176` 的权限名引用 T06 给的写法，T22 留下的那一道同时删掉。
- 动作列表宽 236（`SearchView.swift:10`），文字约 136；`Search Only in This Folder` 要 159。先缩短英文，再看要不要加宽。
- 旁白用「，」连成一串的（`SearchModel.swift:29` 等）改成列表格式。
- 占位字是把来源名连起来的，用 `Words.locale` 的列表。

完成标准（另加总览里那五条）：

- [ ] `apptest.sh <目录>` 跑「搜索规则」「组件的搜索来源」「搜索面板的按键」「搜索接进应用」「功能未开启」「菜单栏常用项」「交入的内容怎么认」「交入后能做什么」通过，要屏幕的记待补
- [ ] 中英两种界面下 `settings`、`设置`、`sz` 都能搜到设置；搜索面板里 `clipboard`、`translate` 能找到对应的动作，用例加进「中英互搜」，两种语言各跑一次
