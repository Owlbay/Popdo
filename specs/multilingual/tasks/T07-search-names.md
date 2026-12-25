# T07 中英互搜

指派：opus　　依赖：T02、T03（用户已过目）、T04、T05（都改到同样的文件：`Manifest.swift`、`SidebarModel.swift`、录屏与动图的组件）

背景：现在中文界面打 `screenshot`、`record`、`clipboard` 都是 0 条，打 `pin` 出来的全是拼音误中。规格第 7 节。做完这张，第一步就能单独交付。

范围：

- 要改
  - `Core/Contracts/Manifest.swift`：三种描述各加一个「只供搜索」的字段（默认空、用到时才取）；各加一个收 `Name` 与别名的初始化写法，原来收 `String` 的保留。
  - `Core/Contracts/CommandSearch.swift`：第 7 节的收紧规则与同级次序。
  - `App/Settings/SidebarModel.swift` 的 `matches`、`SidebarEntry.swift`、`Features/FeaturesPage.swift` 里造侧栏行的地方：侧栏查找也走同一规则，名称要连同其他语言的一起带过去。
  - 名称换成 `name(…)`、`synonyms(…)`，配英文：截图、编辑、贴图、长截图、录屏、动图、窗口布局、听写、识字、查快捷键的组件清单（含识字、语音两个外接组件）；`App/Composition/Plugins.swift` 的九个插件头**全部**归这张卡，连同搜索、剪贴板、翻译三个。
  - 新建 `AppTests/SearchNameTests.swift`（套件「中英互搜」）。
  - 以上各模块的 `Localizable.xcstrings` 与 `AppWords` 的表。
- 不许碰：`App/Shell/HostComponent.swift`、`App/Shell/Search`（T27），搜索、剪贴板、翻译三个插件目录里的组件清单（T24 至 T26）。它们的字段默认为空，行为不变。所以做完这张，设置侧栏里搜 `clipboard` 找得到「剪贴板」页，搜索面板里还没有：面板按插件名找要改 `CommandSource.swift`、`FeatureSource.swift`，归 T27。

要点：

- 「也叫…」里仍只有当前语言的别名，另一种语言的字不显示、不念。
- 只搬名称，别的字不动，所以这些目录仍留在「还没搬」清单里。
- 转写结果记住，不在每次按键时重算。
- 用词照 T03 的表。
- 「钉住」没有 `.search` 入口（`PinComponent.swift:12`），搜索面板里本来就查不到，`pin` 应该中的是「从剪贴板钉住」。
- 组件清单是只算一次的常量，同一个进程里换不了语言，英文界面要另起一次测试进程。
- 英文照 `glossary.md` 抄。表里的英文别名用「, 」隔开，中文仍用「、」；`synonyms` 两种都要认。
- 类型里自己有 `name` 成员时，直接写 `name("…")` 会先找到那个成员，要避开。没搬的模块里用了 `name(…)`、`synonyms(…)`，那个模块的翻译表也必须同时配齐，T02 的检查会查。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(ContractsTests|ShortcutsMapTests)\.'` 通过；`CommandRoutingTests` 由主会话补跑（见总览「每张卡都要满足」）
- [ ] `ContractsTests` 新用例：自造的动作，规格第 7 节规则表每一行都有「该中」和「不该中」，另测同级次序。它不依赖插件，测不了真实名称
- [ ] 「中英互搜」：真实清单、组件都打开，用搜索面板的取法（`actions(for: .empty, from: .search)` 再排序）。中文界面 `screenshot`、`pin`、`record`、`dictation`、`OCR` 的首条正确，`pin` 的首条是「从剪贴板钉住」；设置侧栏搜 `clipboard`、`translate` 各找到自己那一页
- [ ] 同一套件用 `TEST_RUNNER_POPDO_LANGUAGE=en apptest.sh …` 再跑一次：`截图`、`jt`、`jietu` 与规格的规则一致；`an`、`c` 的条数不比只认英文时多。两次都有条数，跳过不算
- [ ] 每个改过的动作，中文标题、别名与改前逐字相同
- [ ] `apptest.sh <目录>` 跑「筛选菜单」「搜索规则」「组件的搜索来源」「交付清单」「登记骨架」「快捷键分组」通过
- [ ] 每次按键的耗时不超过改前（同一组动作，写出前后数值）
