# T26 搜索插件

指派：opus　　依赖：T02、T03、T06、T07、T08、T10（同一份 `Contracts` 的翻译表），且 `feat/search-navigation` 的 T16 已验收、已合入

范围：`Plugins/Search`（Common、Apps、Files、Index），以及 `Core/Contracts` 的 `SearchSource.swift`、`FileWork.swift`，合入前数过 218 处，合入后重数。

照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- `FoldersModel.swift:102` 的 `scope == "这个目录"` 改成按情形各写一整句。
- 筛选写法（「大小:」「种类:」等，以合入后的代码为准）中英两套都认，与界面语言无关。
- 家目录的「桌面、文稿、下载」（`FileQuery.swift:180`、`Merge.swift:60`、`IndexReader.swift:192`）：显示跟界面语言，匹配时中文、英文、磁盘上的原名都认。索引里不存译名，换语言不用重建。
- 应用名照系统给的，不另取别的语言的名字（规格第 7 节）。
- 用户的应用别名、目录名照原样。
- 大小、日期照规格第 5 节（`FileRows.swift:22-28`、`FoldersSection.swift:113-121`）。

完成标准（另加总览里那五条）：

- [ ] `pkgtest.sh <目录> --filter '^(SearchCommonTests|SearchAppsTests|SearchFilesTests|SearchIndexTests|SearchFlowTests)\.'` 通过
- [ ] 新用例：两种界面语言下 `桌面/a`、`Desktop/a` 都命中同一个文件
- [ ] 换语言前后索引文件没有变化；10 万项的查询耗时不比改前高
