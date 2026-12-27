# T22 菜单、提示、功能管理

指派：opus　　依赖：T02、T03、T04、T06、T07、T08

范围：`App/Shell`（除 `Search/` 与 `HostComponent.swift`）、`App/PluginCenter`、`App/ActivityInspector`、`App/Composition`，172 处，字进 `AppWords`。`SelectedTextService` 没有要译的，从清单里删掉。

照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- 开工前确认 `mouse-scroll` T03 是否已改 `SystemPermissions.swift`、`FailureNotice.swift`；正在改就先做别的文件，这两个最后做。`AppDelegate.swift` 有一行 `search-navigation` 在改，同样避开。
- 产品名只有一处来源，中英文都是 Popdo。菜单、按钮不带名字；句子里的写整句分别译。
- 权限的 `title`、`systemTitle`（`FailureNotice.swift:112-123`）换成引用 T06 给的写法，删掉这一份；`Search/SearchView.swift:176` 也在用 `title`，它归 T27，这里先留着转一道。
- 失败提示按动作挑标题（`titles` 表）保留，只取字。「停止后才能截图」「回到录屏」要能带任意功能名，英文换成不变形的句式，如 `Stop “Record Screen” first`。
- 主菜单（`MainMenu.swift`）是手写的，系统不会替我们译。
- 状态图标、菜单活动行的时长与百分比照规格第 5 节。
- 跨进程、跨启动会留下来的文字（功能页的失败记录）先查清存不存盘，存的话改存代号；查到的写进报告。
- `PluginCenterDialogs.swift`「重置设置」的确认文字（`feat/clipboard-unlimited` 新加）把「已有历史的保存时间和上限不变」按条件接在后面，改成两句完整的话。
- `FailureNotice.swift`、`PermissionsDataModel.swift` 的权限名换成引用 T06 以后，在 macOS 27 上会显示「无障碍」「隐私与安全」（决策 14）：这是唯一允许的中文变化，对照出图时不算出错。设置里搜新旧两个名字都找得到「权限」那一行。

完成标准（另加总览里那五条）：

- [ ] `apptest.sh <目录>` 跑「菜单里的活动任务」「授权状态」「授权提示」「分层菜单」「菜单栏图标」「菜单按声明生成」「菜单栏活动状态」「正在运行页」「占用空间组」「名称与图标」「去开启的去处」「按需权限」通过，要屏幕的记待补
