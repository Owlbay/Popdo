# T20 文件检索与范围筛选

归属：搜索 search / 文件 search.files　　指派：opus　　依赖：T03

照哪些画板：SearchFile、BaseSearchFileActions、BaseSearchBody、BaseSearchBusy、BaseSearchFail、BaseSearchNone、BaseSettingsSearch、BaseFolderAdd 的「不查找」

另注：文件一律双行；「不查找」是全局的；预览栏由条目决定

背景：本卡负责有权访问的 Spotlight 来源与通用结果面板，T21 负责独立名称来源，分批回传名称、路径筛选、类型和可选正文命中，提供预览、定位和复制路径。

范围：Plugins/Search/Files 及对应测试。本卡只登记自身模块，不改其他插件或组件的内部实现、无关配置或设计标准。路径约定见[任务索引](README.md)。

需求范围：FIL-01 至 FIL-07。以本卡职责为界，协作插件的实现由对应卡负责。

完成标准（[功能需求文档](../spec.md) A03）

- [ ] 两个目录放同名文档，缩小范围后只找到目标，正文独有词仅在开启正文搜索时命中。
- [ ] 撤权、外盘断开和查询乱序时，无过期结果覆盖或误打开；Spotlight 来源不遍历目录，无法查询时提示正文不可用且不阻塞其他来源。
- [ ] 本卡测试与宿主构建通过，记录验证环境与结果，未交付的协作模块用测试替身验证。
