# T04 面板：逐层浏览与按键

指派：opus　　依赖：T03

背景：进入、回上一级、回到原来的搜索，都是面板的事，来源只给去处。

范围：

- 要改：`App/Shell/Search/SearchModel.swift`、`SearchPanel.swift`、`SearchView.swift`；`Shared/Look/SearchParts.swift`（路径）；`AppTests/SearchSourceTests.swift`、`SearchTests.swift`。
- 不许碰：`Core/Contracts`、`Plugins/Search`、`PanelDismissal.swift`（现有的 `keeps` 够用，在 `resignKey` 里把「正在等」并进去）。

要点：

- 照规格第 2 节的按键表。选中的不能进入时按 Tab，提示音，不切类别、不移焦点。
- 面板记一叠「文字、标签、类别、选中的是谁」。进入时压一层；Esc 一次回到最初那层；收起就清空，不落盘。直接写路径进来的，Esc 回到空输入。
- 退出浏览是单独的一步，不放进 `back()`：交入内容时会反复调用它直到退不动，放进去会丢掉位置。
- 回上一级后选中刚才出来的那一项，用 `isSamePlace` 找；它不在了就选第一项。
- 进入前先把写完整的筛选提成标签，再清掉文字。只留 `isFilter` 的标签；位置标签换成新的，不追加。
- 每次改字提标签时，把当前位置标签一起传进去，逐字打的路径才走得下去。
- 来源给了 `place` 就替换现在的位置标签，不重问。判断「原词重试」时位置用 `isSamePlace` 比，替换前的旧标签也算同一处，否则点「重试」会丢掉选中和类别。
- 退格先删字；删空后末位是筛选标签就先去掉它，只剩位置标签才回上一级。输入法组词时全部让给输入法。
- 正在等某个文件夹第一次列出时，面板不因失去键盘收起；列出或失败后恢复原规则；那时面板不是键盘窗口，就调 `raise()` 拿回来，否则 Esc 送不到，点别处也收不掉。

完成标准：

- [ ] `apptest.sh <目录> -only-testing:AppTests/组件的搜索来源 -only-testing:AppTests/搜索面板的按键 -only-testing:AppTests/面板里交入 -only-testing:AppTests/面板收不收起` 通过
- [ ] `AppTests/失去键盘时的面板` 通过，或退出码 75 并写明待补
- [ ] 测试覆盖：三层进退、Esc 一次回原处、回上级后选中的是谁、带着筛选进去再回来、组词时不抢键、浏览中粘贴图片再 Esc 位置还在、输入 `合同/2026` 后进入「2026」不再受「合同」限制
