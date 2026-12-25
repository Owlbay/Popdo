# T19 面板：只用键盘也走得通

指派：opus　　依赖：T05

背景：核对时发现按钮、卡片与撤销只能用鼠标（HST-07 要求键盘可达），「换个目录…」之后按 Esc 会丢掉原来的词。移到废纸篓接上之前要修好。

范围：

- 要改：`App/Shell/Search/{SearchModel,SearchPanel,SearchView}.swift`；`App/Shell/HostComponent.swift` 只加固定按键；对应的 `AppTests`。
- 不许碰：`Plugins`、`Core/Contracts`。

要点：

- ↑↓ 按画面次序走过结果行、提示条里的按钮、选目录卡的勾选项与按钮、没有结果时的按钮。停在按钮上时回车执行它，停在勾选项上时空格切换它；停在结果行上时，空格照旧是打字。
- 没有任何可执行的行时，回车执行第一个按钮。有结果时，默认选中仍是第一条结果，不能落到按钮上。
- 选中的按钮有看得见的样子，旁白念得出。晚到的结果不抢选中，这条不变。
- 输入框没有可撤销的字、底栏有「撤销」时，⌘Z 执行它；输入框有可撤销的字时，⌘Z 仍是撤销打字。改名时只管字。
- 「换个目录…」与从别处换上目录标签之前，记下原来的字、标签与类别；Esc 和点标签上的 × 都原样放回，再按 Esc 才收起。

完成标准：

- [ ] `apptest.sh <目录> -only-testing:AppTests/搜索规则 -only-testing:AppTests/搜索面板的按键 -only-testing:AppTests/固定按键` 通过
- [ ] 上面每条要点各有一条测试；选目录卡从头到尾只用键盘做完有一条
- [ ] 改完在 `search-navigation` 里跑 `ContractsTests`（用词与颜色检查）通过
