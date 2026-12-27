# K10 登记与接线

指派：opus　　依赖：K05、K09、F03、F04、F06、F08、F09

背景：把新组件登记进应用，并把快捷键目录接上真实的数据：Popdo 自己的键来自 `HotkeyCenter` 和动作目录，这一段只有应用层做得了（规格第 9 节末尾、键 10）。做完这张卡，用户能从菜单和搜索打开面板。

范围：

- 要改
  - 新建 `App/Composition/KeyDirectory+Registration.swift`：登记能力 `.keyDirectory`，把自己的绑定、状态、固定按键喂给它，「重新核对」接到 `HotkeyCenter.recheck()`。它是公共部分，不随这个功能开关，快捷键页也用它。
  - 新建 `App/Composition/Shortcuts/Map+Registration.swift`：登记组件；在 `settings` 里登记 K09 的权限一行，`SettingsSection(component: shortcuts.map, slot: .page(order: 0))`。
  - `Packages/Toolkit/Sources/Core/Hotkeys/HotkeyCenter.swift` 与 `Packages/Toolkit/Tests/HotkeysTests/`：只核对下面「重新核对的三条」，缺哪条补哪条。F09 之后这个目录归本功能；别的行为不动。
  - 新建 `AppTests/ShortcutMapTests.swift`，套件名「全部快捷键接入」，**不带** `.ownsScreen`，只测模型和目录翻出来的条目。
- 主会话加：`App/Composition/Plugins.swift` 的 `registrations` 一行、插件头 `shortcuts` 那一行的名称与图标（「查快捷键」、`command`；头和次序 90 由 F03 留好，类别也由 F03 归到「查找」，`Categories.swift` 不用改）。
- 不许碰：`StatusMenu.swift`、`SearchPanel.swift`、`HotkeyCenter` 里 `recheck()` 以外的部分、组件内部、`KeyDirectory` 里的判定。
- 可参照：`App/Composition/Selection+Registration.swift`、`App/Composition/Capture/` 下的几个登记文件；`App/ShortcutSettings/ShortcutModel.swift` 的 `status(of:)`（现在怎么分辨功能没开启和缺搭配）。
- 照画板：KeysMenu、KeysSearch、KeysSettings。

要点：

- **只转述，不判断。** 快捷键中心的 `BindingState` 有五种：`unbound`、`active`、`suspended(原因)`、`conflicted(.occupied / .reserved / .system)`，以及 F09 新增的 `paused`。原样喂给目录，连同撤下的原因：
  - `suspended(.disabled(组件))`：功能没开启，带上那个组件。
  - `suspended(.missing(能力))`：缺搭配，带上能提供这个能力的功能（可能没有）。
  - `suspended(nil)`：正在录入或全局键被临时暂停，按生效喂。
  - `paused`：这个功能的全局键被用户整体暂停，喂 `.idle`（规格第 5 节「表里没有的组合」：照常列出、键帽半透明、不写原因、不计冲突）。
  - 别的撤下原因：照原样喂，并在报告里写明是什么时候出现的。
- 「与自己的另一个动作同键」「占用者是系统的哪一项」「是不是撞上固定按键」都不在这里算，那是目录的事（规格第 5 节）。这里不要出现「六种状态」之类自己归并的东西。
- **重新核对的三条**（K04 的对照表，F09 没有写明）：
  - 没有任何绑定的状态变化时，不发变化通知。面板与快捷键页都订阅它，乱发会引起多余的刷新。
  - 一次核对里系统保留键最多读一次，不是每个绑定读一次。
  - 正在录入、或全局键被 `pauseAll()` 撤着时，不注册任何键，结束后按原样恢复；组件被单独暂停的键同样不注册。保存的绑定从头到尾不动。
- **一行权限不要重复画**：F06 如果已经在功能页通用地画出可选权限的三态，这里就不登记那个设置区，并在报告里写明。
- 固定按键只给界面规格里「列出」的那些，与快捷键页「固定按键」子页同一份（同名的并成一行，现在是 16 行）。
- 排序用快捷键页的类别次序。
- 菜单和搜索不用另写：动作声明了入口就会出现。只核对它落在「全部工具」的「查找」一段。
- 没开启这个功能时，菜单和搜索里没有它，快捷键页照常。

完成标准（「通过」的定义见 [README](README.md)）：

- [ ] `pkgtest.sh <工作目录> --filter ContractsTests` 通过（含依赖方向）
- [ ] `apptest.sh <工作目录> -only-testing:AppTests/全部快捷键接入` 通过，至少包含：「全部工具」的「查找」一段里有「全部快捷键」；搜索「查快捷键」「键位」「冲突」「shortcut」都找得到它；它没有默认的全局键；规格第 5 节第一张表 1–13 行各造一个真实的快捷键中心状态，翻出来的条目原因与表里一字不差；保存的数据里两个动作同键时，后注册的那个写的是「「某某」在用」而不是「已被占用」；固定按键是 16 行；功能关掉后菜单里没有它；暂停某个功能的全局键后，它的键照常列出、`trouble` 是 `.idle`、没有原因、不计冲突；辅助功能没问过、问过没给两种情况下，这个功能都不算需要处理、侧栏不画三角，「权限与数据」页也不算（最后这一条要等 K07 对照表里标「框架缺」的那处补上；没补上就写进报告，不要自己改那个文件）
- [ ] `apptest.sh <工作目录> -only-testing:AppTests/搜索规则` 通过
- [ ] 要屏幕（主会话，用户离开时）：`pkgtest.sh <工作目录> --filter HotkeysTests` 通过，「重新核对的三条」各有一例，都用假的注册器
- [ ] 要屏幕：`apptest.sh <工作目录> -only-testing:AppTests/空宿主 -only-testing:AppTests/分层菜单 -only-testing:AppTests/菜单栏图标 -only-testing:AppTests/搜索面板 -only-testing:AppTests/功能页` 通过
- [ ] 要屏幕：`pkgtest.sh <工作目录>` 通过（整包）
