# T04 设置里选用哪些、排次序

指派：sonnet　　依赖：T02

背景：让用户自己定面板有哪几个模式、什么次序。

范围：

- 要改：新建 `App/Shell/Search/SearchModesSection.swift`；`App/Composition/Composition.swift` 登记设置区；设置区在两个组件都关着时不显示的话，改 `App/Settings/Features` 里决定显示的那一处；`AppTests` 的「搜索模式」补设置部分。
- 不许碰：`SearchModel.swift`、`SearchView.swift`、`App/Settings/General`。
- 参照：拖动、⌥↑ ⌥↓、旁白的「上移」「下移」照 `App/FavoriteCommands/FavoritesSection.swift`；登记照 `WebSearch.section`，次序排在「目录」（`order: 10`）前面。

要点：

- 照规格第 6 节。拖动的手势与换位计算和常用项相同的部分共用一份，不抄。
- 「搜索模式」能在设置的查找里找到，别名：模式、类别、Tab、search mode。

完成标准：

- [ ] 应用测试 `-only-testing:AppTests/搜索模式 -only-testing:AppTests/固定按键` 通过，另跑常用项所在的套件
- [ ] 各有测试：开关、排序后存下的内容；最后一个关不掉；两个组件都关着时这一组还在
- [ ] 真窗口截图：默认、五个全开、一行「未开启」，浅色深色各一次
