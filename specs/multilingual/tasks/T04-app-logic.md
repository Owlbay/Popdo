# T04 App 里拿文字当逻辑的地方

指派：opus　　依赖：无

背景：有些代码拿中文比较、当编号、截一段再拼，翻译后会坏。这张卡只拆开逻辑，不翻译，中文界面不变。截图里有一处同样的写法，一起改。

范围：

- 要改

| 位置 | 现在 | 改成 |
|---|---|---|
| `App/ActivityInspector/StorageSection.swift:21` | `label == "清除…"` 才标红 | 按按钮的种类判断；`Core/ActivityLedger/StorageSnapshot.swift` 给出种类 |
| `App/Shell/FailureNotice.swift` 的 `text`、`verb` | 标题等于「没截到图」就当截图 | 按动作归属判断 |
| 同上 `verb`；`App/ActivityInspector/RunningPage.swift:73`；`Packages/Toolkit/Sources/Plugins/Capture/Shot/Shot.swift:264` | 从标题删掉「…」 | `Contracts` 里放一个统一的「去掉末尾省略号」，也认三个点 |
| 同上 `text` 的「」或「」 | 拼接 | 整句加列表 |
| `App/Shell/System/SystemPrompts.swift:124、135` | 单选的名字与某一行相同才并成一行 | `Question` 的单选可以写明并到哪一行；没写的仍按名称 |
| `App/ShortcutSettings/ShortcutModel.swift:176-181`、`App/Shell/Categories.swift:5` | 中文 `rawValue` 兼作组编号 | 编号用英文代号，另有 `title` |
| `App/Settings/SidebarModel.swift:13` | 同上 | 同上 |
| `App/ShortcutSettings/ShortcutModel.swift:199` | 同名的固定按键并成一行 | 清单里写明同组，没写的才按名称 |
| `App/ActivityInspector/RunningPage.swift:41`、`App/Settings/Features/FeaturePage.swift:210` | 用标题作列表编号 | 用稳定编号 |
| `App/Shell/System/SystemPermissions.swift:116`、`App/PluginCenter/PluginCenterDialogs.swift:68` | 没句号就补一个 | 两句分行显示，或由清单写完整 |

- 契约只加有默认值的字段（`Question`、`ActionDescriptor`）。
- 单选并行的调用处 `HistoryConsent.swift` 正被 `clipboard-unlimited` 改，这里不动，由 T25 写明是哪一行。
- `App/PluginCenter/Consent.swift` 不改：它用问题标题记答复，只存在内存里，预演和落实在同一次运行内，语言不会变。标题不同就当面再问，正是它要的保护（同文件 20 行的注释），换成按次序记反而会把旧答复用到新问题上。
- 不许碰：`App/Shell/Search`、`App/FavoriteCommands`、`HostComponent.swift`（归 T27）；`Permission` 的名称表（`mouse-scroll` T03 会改）。

完成标准：

- [ ] 上表每一行有一条用例：把那处的文字换成别的字，行为不变
- [ ] `apptest.sh <目录>` 跑「占用空间组」「正在运行页」「功能管理」「询问」「授权提示」「快捷键分组」「固定按键」「筛选菜单」通过，要屏幕的记待补
- [ ] `pkgtest.sh <目录> --filter '^(ContractsTests|ActivityLedgerTests)\.'` 通过
- [ ] 界面文字除补句号那两处外逐字相同；那两处的新样子写进报告
