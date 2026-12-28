# T01 一次问几类

指派：opus　　依赖：无

背景：默认的「文件」模式要同时要文件夹与文件。现在的请求只能写一类，或者不写（等于「全部」），而「全部」的空白内容、提示、筛选都不一样。

范围：

- 要改：`Core/Contracts/SearchSource.swift`（`SearchRequest.scope`）；`Plugins/Search/Files/FileSource.swift`、`FilesComponent.swift`；`Plugins/Search/Apps/AppsComponent.swift`；要用到时改 `Plugins/Search/Common/FileQuery.swift`；对应的包测试。
- 不许碰：`App`、`Plugins/Search/Index`。
- 参照：`FileSource` 里现有的 `request.category` 判断，逐处看是「全部」还是「只看一类」。

要点：

- 照规格第 7 节。`scope` 为 `nil` 时，每个来源的行为与现在完全一样。
- `scope` 是 `[.folders, .files]`：有「筛选」；空白时列最近打开过的文件与文件夹，没有、又没选过目录时给选目录卡，点过「不用」也给；没有「没找到文件」那行小字；名额用满时底栏照样说「只列出前…」。
- `scope` 不含来源的任何一类时，当场答零条，不创建别的东西。

完成标准：

- [ ] `cd Packages/Toolkit && swift test --filter '^(ContractsTests|SearchFilesTests|SearchAppsTests|SearchFlowTests)\.'` 通过
- [ ] 上面第二条的每一项各有一条测试
- [ ] 现有测试除了补参数，一条断言也没改
