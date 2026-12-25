# E03 一直有类别条，按键写出来

指派：sonnet　　依赖：E02

背景：没打字时看不到类别条；Tab 进入、⇧Tab 上一级、⌃Tab 换类别，界面上一处也没写。

范围：

- 要改：`App/Shell/Search/{SearchModel,SearchPanel,SearchView}.swift`；`App/Shell/HostComponent.swift` 只把三个固定按键改成列出；`Shared/Look/SearchParts.swift` 只给 `CategoryTabs` 加悬停文字；对应 `AppTests`。
- 不许碰：`Plugins`、`Core/Contracts`。
- 画板：SearchSetup、SearchExtraStates 的「选中文件夹、进入以后」。

要点：

- 空输入也画类别条；只有一类来源时仍不画。
- 底栏照规格第 3 节的表，提示都能点，点了与按键一样。至多两个，⌘K 总在最右。
- 有状态文字又放不下时，先省按键提示，不截状态。
- 悬停：类别条「⌃Tab 换类别」；行尾 ›「进入「合同」Tab」。旁白照念。
- 设置的快捷键页列出「进入」「回上一级」「换类别」，每件事只列一个键。

完成标准：

- [ ] `apptest.sh <目录> -only-testing:AppTests/搜索规则 -only-testing:AppTests/搜索面板的按键 -only-testing:AppTests/固定按键 -only-testing:AppTests/搜索面板` 通过
- [ ] 底栏三种情形各有一条测试
- [ ] `pkgtest.sh <目录> --filter '^LookTests\.'` 通过
- [ ] SearchSetup 与「选中文件夹、进入以后」和真窗口截图对照过，浅色深色各一次
- [ ] 叠入后由主会话跑 `ContractsTests`（用词与颜色检查）通过
