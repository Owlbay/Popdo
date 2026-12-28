# P02 组件与搜索来源

指派：opus　　依赖：P01

背景：让短语能被搜到、能复制。做完还没登记，应用里看不到。

范围：

- 新建：`Plugins/Phrases/List/{PhrasesComponent,PhraseSearch,PhrasesReveal}.swift` 与它的 `Localizable.xcstrings`；测试放 `PhrasesListTests`。
- 不许碰：`App`、`Core/Contracts`、别的插件。`leadsFiles` 归 P05。
- 参照：清单、`SearchProviding`、`AppsReveal` 看 `Plugins/Search/Apps/AppsComponent.swift`；命中内容的级别看 `SearchResult.level` 的说明。

要点：

- 照规格第 2、3 节。要用的能力：`.dataFolder`、`.clipboard`、`.reveal`。
- 名称用 `CommandSearch.ranked` 比，不另写一套拼音。内容在后台比，换了词就停。
- 两批都是目前的全部结果，不是增量；第一批 `isFinal` 是假。
- 复制按编号重新取全文。短语读不出来时用 `SearchNotice`，不抛失败，免得面板画「重试」。
- `shutdown()` 里取消并等待自己的查询。

完成标准：

- [ ] `cd Packages/Toolkit && swift test --filter '^(PhrasesListTests|ContractsTests)\.'` 通过
- [ ] 各有测试：名称四级、内容级、没标题、只命中内容时第二行的截取、只列 5 条与底栏那句、空输入与带标签时零条、旧查询晚到不给、复制的字逐字相同、已删掉的不碰剪贴板、读不出来与版本更新的提示、收起后丢掉内存
- [ ] 500 条、每条 4,000 字的耗时写进报告。主线程超过 8 ms 时停下，报告数字，不自己改规则
