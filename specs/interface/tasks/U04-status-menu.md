# U04 菜单栏图标与分层菜单

指派：opus　　依赖：U02、U03

背景：菜单现在是一层平铺，图标是扳手。改成设计稿的样子：新图标（现在是斜的粗 p），首层只放常用项，其余进「全部工具」；有事要处理时图标变橙三角。

## 范围

要改的文件：
- `App/Shell/StatusMenu.swift`（重写菜单的生成）。保留 `StatusMenu.symbol`：`App/Shell/Settings/WelcomePage.swift:16` 还在用它，那一页到 U12 才删，届时一并去掉。
- `App/Shell/HostComponent.swift`：宿主动作的标题、别名、图标；固定键标题里的「拷贝」改「复制」；界面名里的旧名。
- `App/Shell/MainMenu.swift`：第 14 行应用菜单名与「退出」，第 17 行「拷贝」。
- `App/Shell/AppDelegate.swift`：只动与菜单栏图标状态、恢复模式菜单的「正常启动」有关的地方（第 25 行的提示文字改由菜单自己生成；私有的 `restart()` 要能被菜单调用）。
- 新建 `App/Shell/Categories.swift`：功能到类别的映射（菜单和快捷键页共用）。
- 受影响的测试（见下）。

不许碰：`App/Shell/Settings/`、`App/PluginCenter/`、`App/ShortcutSettings/`、`App/Shell/Search/`、`App/Shell/FailureNotice.swift`、`App/Shell/System/`、`Packages/`。`host.plugins` 仍然打开旧的插件中心页（换到「功能」总页归 U12）。

可参照：现有的徽章写法 `StatusMenu.swift:67-74`；活动任务的生成 `StatusMenu.swift:44-66`。

## 照哪些画板

Tray、Menu、MenuDark、BaseMenuAll、BaseMenuAllDark、BaseMenuStates、LongPinHidden。

## 要点

- 结构、类别表、活动行、图标三态、宿主动作的新标题都在规格「5 菜单栏」。
- 快捷键继续用 `NSMenuItemBadge`，不能写成 `keyEquivalent`。
- 活动行有两种来源：`center.sessions` 里的任务；U02 加的「正在保持的状态」。后者一行一个，数量用徽章，点了执行它声明的动作。
- 任务的活动行：任务名与状态写在同一行（「录屏 02:14」），不用副行；操作行不缩进，标题带任务名（「暂停录屏」「停止录屏」「取消录屏」，现在是「停止「录屏」」）。状态行仍可点回任务。
- 「全部工具」的分段照画板 BaseMenuAll：查找｜截图｜编辑与贴图｜语言｜录制与窗口布局｜管理功能…。`Categories.swift` 里放两份映射：快捷键页用的六个类别，和菜单用的段。
- 此刻不可用的常用项不列，不置灰。
- 已作为活动行出现的动作不在「全部工具」里重复。
- 图标「需要处理」的判断放 App 层，订阅 `runtime.changes`。条件见规格同一节；缺权限不算。样子是 p 加橙三角，用 `Look` 的品牌图形。
- 另给一个「重算图标状态」的方法：重置损坏的设置不发 `runtime.changes`，U12 会在重置完成后调用它。本卡只提供方法并测它本身。
- 新增宿主动作 `host.welcome`「首次设置…」本卡不加（归 U12，那时才有窗口可开）。
- 菜单每次打开重建，这一点不变。

## 要改的现有测试

- `AppTests/HostTests.swift`：`:21` 的 `title(_:)` 辅助只读首层，要能读子菜单；`:78` `菜单栏图标有名称_菜单可用且每次重建`（旁白名、标题数组）；`:90` `菜单项点击后执行对应动作`（按序号点，改成按标题点）；`:117` 里断言「插件中心」标题的一处只改标题文字。
- `AppTests/CommandTests.swift` 套件「菜单里的活动任务」：`:42-44` 的辅助；`:46` `排在最前_带状态_可暂停可停止` 的标题数组；`:63`、`:76`、`:91`、`:104`。
- `AppTests/PluginCenterTests.swift`：`:102` `menuTitles`；`:122`、`:262` 里的宿主标题数组。只改菜单与标题断言，别的不动。
- `AppTests/SearchTests.swift`：`:118-119`、`:131` 的标题。
- `AppTests/ShortcutTests.swift`：`:78` `badges` 辅助（要进子菜单）；`:115`、`:123`、`:125` 的「搜索命令」。`:392`、`:402` 断言的是界面名和按键写法，归 U11；本卡把固定键标题「拷贝」改成「复制」后它们若失败，只改标题断言。
- `AppTests/CaptureFlowTests.swift`：`:67` `menu` 辅助；`:195`、`:237`、`:241` 的菜单断言。
- `AppTests/ShotTests.swift`：`:106` `登记后菜单里有五个截图动作_查看时不创建实例`（动作进了「全部工具」）。
- `AppTests/PinTests.swift`：`:222` `菜单栏可恢复_…`（改为点活动行）。
- 新增套件「分层菜单」「菜单栏图标」，内容见规格 B06、B07、B08。

## 完成标准

- [ ] `xcodebuild -scheme Popdo -destination 'platform=macOS,arch=arm64' test` 全部通过，含新增的「分层菜单」「菜单栏图标」。
- [ ] `cd Packages/Toolkit && swift test` 全部通过。
- [ ] `grep -n "MacToolkit\|拷贝\|插件中心" App/Shell/StatusMenu.swift App/Shell/HostComponent.swift App/Shell/MainMenu.swift` 只剩别名里的「插件中心」。
- [ ] `grep -n "static let symbol" App/Shell/StatusMenu.swift` 仍有输出（留给 U12 删）。
