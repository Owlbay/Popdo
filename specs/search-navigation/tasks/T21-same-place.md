# T21 编辑过的文件仍算同一个常用文件

指派：opus　　依赖：T13；排在补充规格 E02 之后（都改 `FilesComponent.swift`）

背景：很多应用存盘时用新文件换掉旧的，文件号随之改变。T13 照旧卡面认文件号，常编辑的文档次数一直归零，也不出现在「最近打开的」里。用户 2026-12-25 定：位置和名称没变，就算同一个。

范围：

- 要改：`Plugins/Search/Common/OpenCounts.swift`、`Plugins/Search/Files/{FilesComponent,Merge}.swift`；`SearchCommonTests/OpenCountsTests.swift`、`SearchFilesTests/FrequentTests.swift`，受影响的断言。
- 不许碰：面板、`Core/Contracts`、`Index`、应用那一份的认法（仍是包标识加路径）。

要点：

- 照规格第 7 节与决策 17。文件认位置加种类：同一位置由文件变成文件夹（或反过来）不算同一个。不再存文件号。
- 只影响次数与「最近打开的」。会动磁盘的操作仍认设备号加文件号，「认得准才动」不变。
- 改名、移动以后位置变了，次数照旧从头记。
- 「最近打开的」仍先看还在不在、有没有被略过；撤了权、不在线的目录里的一个也不碰。
- T13 还没发布过，不写旧数据的转换；但带着文件号的那一段要读得出来，或只丢它自己，不能连累目录清单。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(SearchCommonTests|SearchFilesTests|SearchFlowTests|ContractsTests)\.'` 通过
- [ ] 真的临时文件用「写新文件再换名盖掉」的办法存盘：次数接着算，仍在「最近打开的」里
- [ ] 同一位置文件换成同名文件夹：不算同一个
- [ ] 存盘后在旧的那一行上按改名、移到废纸篓：照旧被拒绝
