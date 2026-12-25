# T03 面板：分组与类别

指派：opus　　依赖：T01、T02

背景：现在所有来源按级别混成一列。这张卡把它变成四组，并加类别切换。

范围：

- 要改：`App/Shell/Search/SearchModel.swift`、`SearchView.swift`、`SearchPanel.swift`（⌃Tab、⌥↑↓、⌘ 数字）、`CommandSource.swift`；`App/FavoriteCommands/FeatureSource.swift` 只加类别；`Shared/Look/SearchParts.swift`；`AppTests/SearchTests.swift`、`SearchSourceTests.swift`、`SearchPluginTests.swift` 里「三类混排」一条，以及「执行时已经没了」那条的次序（应用在文件前）。
- 插件里只许加声明：`AppsComponent.swift` 与 `FilesComponent.swift` 的来源声明写 `categories`，`FileRows.swift` 按种类与 `Packages.contains` 写 `category`。不加的话，应用与文件会沉到列表最后。
- 不许碰：`Core/Contracts`、插件的其他部分、交入的行为。

要点：

- 照规格第 1 节。组的次序、4 条上限、组末一行都由面板算；来源只管给类别与条数。
- 来源没给某一行的类别时，用它声明里唯一的那一类；声明了几类又没给的，不归类。
- 失效行按「组加组内位置」留位。选中过的行不因上限收走。保护选中的几条现有测试原意不变，不许删。
- 按下 ⌘ 时定下编号对应的行，松开前不重排。有动作自己占了那个键时，动作优先。
- 换类别要重新问来源，带上类别；没有这一类的来源不问。
- 有位置标签时不限 4 条。组内先排这一层的，再排 `isDeeper` 的，中间画一道分界。
- 提示条按类别放进各组；没写类别的仍在末尾。有 `options` 的画成卡：勾选项加全部按钮，高度照实算，不套固定的 44。
- 没有结果时画 `emptyText`，按钮照旧用 `emptyActions`。

完成标准：

- [ ] `apptest.sh <目录> -only-testing:AppTests/搜索规则 -only-testing:AppTests/组件的搜索来源 -only-testing:AppTests/搜索面板的按键 -only-testing:AppTests/搜索接进应用` 通过
- [ ] 新测试：先到的被选中，又来 60 条更像的，移开再按回去还是它；按住 ⌘ 时来了新结果，数字对应的行不变；浏览含 10 个文件夹、10 个文件的位置时 20 行全在；选目录的卡能勾、三个按钮都在
- [ ] `AppTests/搜索面板` 通过，或退出码 75 并写明待补
