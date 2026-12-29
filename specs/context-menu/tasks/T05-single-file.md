# T05 文件来源只答一个文件

指派：opus　　依赖：T03、`feat/search-modes` 合入

背景：「用 Popdo 处理…」要在面板里只列一个文件，动作用现成的。照规格第 5、7 节。这张卡做完，界面上还看不出变化。

范围：

- 要改：`Plugins/Search/Common/FileQuery.swift`（`FileToken.only`）；`Plugins/Search/Files/FileSource.swift`、`FilesComponent.swift`；测试 `SearchCommonTests`、`SearchFilesTests`（新文件 `OnlyFileTests.swift`）。
- 不许碰：`FileActions.swift`、`Index/`、偏好的结构、`Core/Contracts`。
- 可参照：`FileToken.choosing` 怎么另起一种 `mode`；`askOpened` 怎么凭路径看一眼、拼出 `FileHit`。

要点：

- 只问磁盘这一个路径：不问索引、系统搜索，不列上级文件夹。
- 带设备号与文件号，否则改名、移到废纸篓都不会给。
- 文件不在了、没有权限：仍答一行，写明原因，不是「没有结果」。
- 应用也在这里答，应用来源对这个标签答空，不出现两行。
- 又写了字时来源当作没有这个标签；标签由面板在 T06 去掉。

完成标准：

- [ ] 测试：图片、视频、普通文件、应用、没有后缀的文件、被「不查找」排除的文件各答一行，动作与搜到它时相同；磁盘替身记下的读取里没有上级文件夹；索引与系统搜索的调用次数为 0
- [ ] 测试：这个标签存进再读出来不变；用手打的路径得不到它
- [ ] `swift test --filter '^(SearchCommonTests|SearchFilesTests|SearchAppsTests)\.'` 通过
