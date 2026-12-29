# T03 两组各自恢复默认

指派：opus　　依赖：T02

背景：目录或「不查找」改乱了，一步回到默认。会删索引，所以先说清删什么、再动手。

范围：

- 要改：`Shared/Look/Settings.swift`（组标题右侧的恢复按钮，与 `CardGroupAddButton` 同样大小）；`Index/Settings/FoldersSection.swift`、`FoldersModel.swift`；`Files/Settings/ExcludeSection.swift`、`FilesSettingsModel.swift`；三处的测试与 `Localizable.xcstrings`。
- 不许碰：`App/`、`Core/Contracts`、`Index/IndexStore.swift`、`FilesSettings` 的字段。
- 参照：询问照 `FoldersModel.remove`；名称连写用 `QuotedNames`；写偏好照两个模型各自的 `change`。

要点：

- 规格第 5 节的表与下面几条。说明文字照会真的变的来拼，中文英文分别看一遍通不通顺。
- 先认出个人文件夹、再问、再写；整份只写一次，中途失败时原来的目录一个不少。
- 问的时候别处可能改了目录（面板上也能加），写的时候照最新的算，不拿问之前的旧清单覆盖。刚加的目录不在说明里的，留着。
- 认个人文件夹用 `RootRecord.isSame`，不比名称。

完成标准：

- [ ] `swift test --package-path Packages/Toolkit --filter '^(SearchIndexTests|SearchFilesTests|LookTests|ContractsTests)\.'` 通过
- [ ] 目录有测试：只有个人文件夹、一个都没有时不出按钮；取消不改；确定后只剩个人文件夹，编号不变、暂停取消；没加过的加上；读不了、存不下时不变；问的时候新加的留着
- [ ] 不查找有测试：与默认相同（不论次序）不出按钮；多了、少了、关了一组缓存各自的说明；确定后别名、固定、打开次数、终端、目录都没变
- [ ] 应用测试 `-only-testing:AppTests/设置区 -only-testing:AppTests/各主题出图` 通过
- [ ] 离屏图：两组有按钮和没有按钮、两个询问，中英文、浅深色
