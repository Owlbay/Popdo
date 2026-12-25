# T05 面板：动作层、复核与撤销

指派：opus　　依赖：T04

背景：动作要从 5 个变成十几个，还有会改磁盘的。现在的动作层装不下，失败时面板又已经收起。

范围：

- 要改：`App/Shell/Search/SearchModel.swift`、`SearchPanel.swift`、`SearchView.swift`、`QuickLookPanel.swift`、`SearchImages.swift`；`App/Shell/HostComponent.swift` 登记规格第 1、2、4 节里面板认的全部新键；`App/Shell/AppDelegate.swift` 只把 `.notices` 传给面板（面板的新参数给默认值）；`AppTests/GlobalKeyTests.swift` 里写死面板按键的那一条；`App/ContentIntake/IntakeDrop.swift` 只加「不收自己拖出去的」；`Shared/Look/SearchParts.swift`；对应应用测试。
- 不许碰：`Core/Contracts`、`Plugins/Search`。

要点：

- 执行次序：复核 → 排上动作 → 收起面板。后两步的先后不能变，否则动作打开的窗口拿不到前台（现有注释写了原因）。
- 复核期间：再按回车不算；超过 200 毫秒转圈；Esc、换词、移动选中、换类别、收起都作废它。回来后先核对面板与选中的行没变。
- 面板自己写上的「变灰原因」与「已处理」要单独记，重排时盖上去，换词才清。否则下一批结果一到就没了。
- 按键照规格「按键在哪里有效」一表，逐格实现。新键登记成不列出（`isListed: false`），快捷键页不变。
- `change` 做完面板不收：底栏写结果与「撤销」，下次输入时撤下。那一行写成已处理，不能写成「文件不在原处了」。正在做的时候 Esc 是取消；面板被收起时照常做完，结果用现有的通知说。
- 确认、改名、下一层都在层里，不弹窗：弹窗会让面板失去键盘而收起。
- `opensWindow` 的动作从开始到返回，面板不收起；返回后（含取消）面板还开着就调 `raise()` 拿回键盘。
- 拖出：按下就复核，已通过才拖得起来。结果行上关掉按背景拖动窗口。
- 右键菜单与动作层是同一份。悬停显示完整路径。底栏的「⌘K 更多动作」可点。
- `isRemote` 的行不取缩略图。旁白照规格第 4 节末。

完成标准：

- [ ] `apptest.sh <目录> -only-testing:AppTests/组件的搜索来源 -only-testing:AppTests/搜索面板的按键 -only-testing:AppTests/搜索面板的图标与缩略图 -only-testing:AppTests/面板里交入 -only-testing:AppTests/固定按键 -only-testing:AppTests/快捷键页的说法 -only-testing:AppTests/全局键的暂停与定位 -only-testing:AppTests/搜索规则 -only-testing:AppTests/搜索接进应用` 通过
- [ ] 按键表每一格一条测试，含：改名时 ⌘⌫ 不动文件、空格能打进名称、选中了字按 ⌘C 复制的是字
- [ ] `AppTests/搜索面板的真窗口` 加一条，用带 `verify` 的替身来源：执行前失效，面板不收、行变灰、词还在；再加一条：选文件夹窗口取消后键盘回到面板。连同 `AppTests/搜索面板` 通过，或退出码 75 并写明待补
