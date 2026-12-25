# T17 面板：选好文件夹后放手

指派：opus　　依赖：T05

背景：T05 照原规格做成「从开始到返回，面板都不收起」。复制要几分钟时，面板一直浮在最前，做完还从用户正在打字的应用抢走键盘。复制之后原件那一行也被标成「已处理」，打不开。用户 2026-12-25 定了改法，见规格决策 15。

范围：

- 要改：`App/Shell/Search/SearchPanel.swift`、`SearchModel.swift`；`Packages/Toolkit/Sources/Core/Contracts/SearchSource.swift` 只给 `SearchOutcome` 加一个有默认值的标记；`AppTests/SearchActionTests.swift`，要屏幕的一条在 `AppTests/SearchPluginTests.swift`。
- 不许碰：契约的其他部分、`Plugins/Search`、`PanelDismissal.swift`。

要点：

- 动作打开的窗口还在时，面板失去键盘不收起。面板拿回过一次键盘，就当那个窗口已经关了：之后失去键盘照常收起，正在做的照常做完，结果与「撤销」由现有的通知说。
- 动作返回时面板还开着、又没拿回过键盘：用户还在我们这里就拿回来；已经切到别的应用就不抢，面板收起，有结果或出错时由通知说。「选其他应用…」新打开的应用算切走。查前台应用的办法要能在测试里换掉。
- 取消选文件夹窗口后，键盘仍回到面板，词和选中都还在。
- 标记为「原来那一行还能用」的，做完不标「已处理」，照常能打开、预览、拖出；底栏的结果与「撤销」不变。没标的照旧。
- 现有的「正在做时 Esc 是取消」「收起后又打开不算这里」不变。

完成标准：

- [ ] `apptest.sh <目录> -only-testing:AppTests/搜索面板的动作 -only-testing:AppTests/搜索面板的按键 -only-testing:AppTests/失去键盘时的面板 -only-testing:AppTests/面板里交入` 通过
- [ ] `pkgtest.sh <目录> --filter '^ContractsTests\.'` 通过
- [ ] 上面每条要点各有一条测试，含：拿回键盘后再失去键盘，面板收起、改动做完、通知里有「撤销」；返回时前台是别的应用，没有调用拿回键盘
- [ ] 要屏幕的「选文件夹窗口取消后键盘回到面板」照新规则改好；退出码 75 写明待补
