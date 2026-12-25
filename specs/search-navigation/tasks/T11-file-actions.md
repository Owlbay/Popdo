# T11 文件与文件夹的操作

指派：opus　　依赖：T06、T10、T17

背景：把规格第 4 节「文件与文件夹」一表接到结果上。

范围：

- 要改：新文件 `Plugins/Search/Files/FileActions.swift`，`FilesComponent.swift` 里拼动作的一段；`Common/FilesSettings.swift` 只加终端应用（可选字段）；`App/Composition/Search/Files+Registration.swift`；`SearchFilesTests`、`SearchFlowTests`、`AppTests/SearchPluginTests.swift`。
- 不许碰：`App/Shell`、`Core/Contracts`、`Index`。

要点：

- 每一项的键、确认与限制照表。不提供的就不列，不画成灰的。
- 改磁盘的一律经 `.fileWork`，带着列出时记下的文件戳。没有文件戳就不列这几项。
- 改名当场校验：空的、含 `/` 或 `:`、太长、同名。改了后缀用 `confirm` 再问一次。
- 不给改名、移动、移到废纸篓的位置，照规格那一条逐种判断，含已添加目录的上级。
- 「移动到…」「复制到…」「选其他应用…」「分享…」标上 `opensWindow`。「打开方式」展开时才去查能打开它的应用。
- 「复制到…」的 `SearchOutcome` 填「原来那一行还能用」；移动、改名、移到废纸篓不填。
- 剪贴板里放的是文件本身，不是路径文字。
- 「显示简介」「分享…」照 T06 试出来的结果列或不列。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(SearchCommonTests|SearchFilesTests|SearchFlowTests|ContractsTests)\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/搜索接进应用` 通过
- [ ] 表里每一项各有一条测试；不提供的每种位置各一例；同名位置换成另一个文件后，改名、移动、移到废纸篓都不动它
