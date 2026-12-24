# F11 搜索来源落地与面板扩展

归属：框架　　指派：opus　　依赖：F01、F04、F09

照哪些画板：BaseSearch、BaseSearchApp、BaseSearchBody、BaseSearchNone、SearchFile、WinSearch

另注：面板的测试只造 `SearchModel`，不显示面板。本卡之后 T08（常用项排前、固定）、T09（内容态、拖入）按次序再改这个目录。

背景：`SearchSource`、`SearchItem` 现在在应用层，包里的应用与文件组件够不着；面板还不会画图标、预览栏、条件标签和提示条（[search.md](../design/search.md) 第 3、15 节的 N1 至 N3；[框架扩展设计](../design/framework.md) E10）。

范围：`App/Shell/Search/`、`Sources/Shared/Look/SearchParts.swift`（新）、`Composition.swift` 的接线（不超过五行）及相应测试。只改本卡负责的功能和登记，不改其他插件或组件的内部实现或放宽验收条件。参照[任务索引](README.md)。

需求范围：HST-03、HST-05、APP-03、FIL-03、FIL-04、界面规格第 9 节。

完成标准（[功能需求文档](../spec.md) A01 A02 A05）

- [ ] 应用层自己的 `SearchItem`、`SearchOutcome` 删除，面板与宿主来源改用契约里的 `SearchResult`、`SearchBatch`；现有命令来源搬过去并给出 `level`，原有搜索测试通过。
- [ ] 面板的来源清单 = 宿主来源（固定的加各登记的 `searchSources`）加 `center.searchSources`，随 `center.changes` 重算；组件来源经 `center.search` 查询，首次查询才创建实例；请求号过期的批次不收。
- [ ] 一个来源给出带 `failure` 的批次时，它已经给出的结果留在列表里，底栏给「重试」，只重问这个来源；其他来源不受影响。
- [ ] 跨来源按 `level` 再按来源 `order` 排序；全部同步来源答完后定一次默认选中，此后只有用户能改。
- [ ] 条目：按路径加载图标（只为可见行）、预览栏、Quick Look（空格与 ⌘Y）、描边标签；条目动作带按键并由面板分发、可抛错并用 `failureTitle` 提示、可改写查询。
- [ ] 输入行：条件标签（输入法没在组词时经 `center.liftSearch` 问来源，不创建实例；退格删末位标签）、右侧控件（`SearchControl`，点了调 `toggle` 后原词重查）；带标签的请求不问不认标签的来源。
- [ ] 提示条带文字、图标与按钮；有提示条时不写「没有结果」；空状态可带按钮。
- [ ] 面板打开前取一次前台窗口（F09 的 `ScreenTargets.frontWindow()`），搜索输入行右侧显示 `usesTarget` 动作的目标应用。
- [ ] 条件标签、结果行、底栏、预览栏的外观在 `Look/SearchParts.swift`，面板与别的组件都能用。
- [ ] 面板收起后没有在途查询、没有图标与缩略图缓存。
- [ ] 本卡测试和宿主构建通过，记录系统版本、开关、权限、真实验证与未测范围。
