# T13 常用的在前

指派：opus　　依赖：T12

背景：每天开的应用，现在会一直排在名称更短的后面。

范围：

- 要改：新文件 `Plugins/Search/Common/OpenCounts.swift`；`Apps/{AppCatalog,AppsComponent,AppsSettings}.swift`；`Files/{Merge,FileSource,FilesComponent}.swift`、`Common/FilesSettings.swift`；`Apps/Settings/{AppsSection,AppsSettingsModel}.swift`、`Files/Settings/{FilesSection,FilesSettingsModel}.swift`；对应测试。
- 不许碰：面板、`Core/Contracts`、`Index`。

要点：

- 照规格第 7 节。只在同一级别里调序，不越级。
- 应用、文件的设置区各一行开关与「清除」：一个设置区只拿得到自己组件的偏好，一行管不了两份。
- 不记输入过什么。应用记包标识加路径，文件记路径与文件号；文件换了就不算同一个（用户 2026-12-25 改定：位置没变就算同一个，见 T21）。
- 只有从 Popdo 打开成功才记。关掉开关就停止记录并清掉。
- 两份偏好的新字段都必须可选：应用那份读不出来时，别名和添加的应用文件夹会显示成空的，下次保存就真的没了。
- 写打开次数不能触发索引重新对账。
- 「文件」类别空输入时列最近打开的，先看还在不在、有没有被略过。
- 次数随时间衰减，用最近日期算，不起定时器。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(SearchCommonTests|SearchAppsTests|SearchFilesTests|SearchFlowTests|ContractsTests)\.'` 通过
- [ ] 用旧版存下的两份偏好解码，别名、应用文件夹、目录清单都在
- [ ] 存下的数据里没有输入过的字；到 500 条与 90 天各有一条测试
