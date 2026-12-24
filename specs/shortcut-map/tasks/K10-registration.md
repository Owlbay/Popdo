# K10 登记与接线

指派：opus　　依赖：K04、K05、K06、K09

背景：把新组件登记进应用，并把快捷键目录接上真实的数据：「一下」自己的键来自 `HotkeyCenter` 和动作目录，这一段只有应用层做得了（规格第 9 节末尾、F10）。做完这张卡，用户能从菜单和搜索打开面板。

范围：

- 要改
  - 新建 `App/Composition/Shortcuts+Registration.swift`：登记组件；登记快捷键目录这个能力，把自己的绑定、状态、固定按键喂给它，「重新核对」接到 K04 的方法。
  - `App/Shell/Categories.swift`：把 `shortcuts` 归到「查找」。
  - 新建 `AppTests/ShortcutMapTests.swift`，套件名「全部快捷键接入」，**不带** `.ownsScreen`，只测模型和目录翻出来的条目。
- 主会话加：`App/Composition/Plugins.swift` 的 `registrations` 一行、`pluginHeaders` 一项（编号 `shortcuts`，名称「查快捷键」，图标 `command`，次序排在「窗口」之后）。
- 不许碰：`StatusMenu.swift`、`SearchPanel.swift`、`HotkeyCenter.swift`、组件内部、`KeyDirectory` 里的判定。
- 可参照：`App/Composition/Selection+Registration.swift`、`App/Composition/Capture/` 下的几个登记文件；`App/ShortcutSettings/ShortcutModel.swift` 的 `status(of:)`（现在怎么分辨功能没开启和缺搭配）。
- 照画板：KeysMenu、KeysSearch、KeysSettings。

要点：

- **只转述，不判断。** 快捷键中心的 `BindingState` 只有四种：`unbound`、`active`、`suspended(原因)`、`conflicted(.occupied / .reserved / .system)`。原样喂给目录，连同撤下的原因：
  - `suspended(.disabled(组件))`：功能没开启，带上那个组件。
  - `suspended(.missing(能力))`：缺搭配，带上能提供这个能力的功能（可能没有）。
  - `suspended(nil)`：正在录入，按生效喂。
  - 别的撤下原因：照原样喂，并在报告里写明是什么时候出现的。
- 「与自己的另一个动作同键」「占用者是系统的哪一项」「是不是撞上固定按键」都不在这里算，那是目录的事（规格第 5 节）。这里不要出现「六种状态」之类自己归并的东西。
- 固定按键只给界面规格里「列出」的那些，与快捷键页「固定按键」子页同一份（同名的并成一行，现在是 16 行）。
- 排序用快捷键页的类别次序。
- 菜单和搜索不用另写：动作声明了入口就会出现。只核对它落在「全部工具」的「查找」一段。
- 没开启这个功能时，菜单和搜索里没有它，快捷键页照常。

完成标准（「通过」的定义见 [README](README.md)）：

- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' build-for-testing` 成功
- [ ] `swift test --package-path Packages/Toolkit --filter DependencyTests` 通过
- [ ] 统一跑（主会话，用户离开时）：`xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test -only-testing:AppTests/全部快捷键接入` 通过，至少包含：「全部工具」的「查找」一段里有「全部快捷键」；搜索「查快捷键」「键位」「冲突」「shortcut」都找得到它；它没有默认的全局键；规格第 5 节第一张表 1–13 行各造一个真实的快捷键中心状态，翻出来的条目原因与表里一字不差；保存的数据里两个动作同键时，后注册的那个写的是「「某某」在用」而不是「已被占用」；固定按键是 16 行；功能关掉后菜单里没有它
- [ ] 统一跑：`xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test -only-testing:AppTests/空宿主 -only-testing:AppTests/分层菜单 -only-testing:AppTests/菜单栏图标 -only-testing:AppTests/搜索规则 -only-testing:AppTests/搜索面板` 通过
- [ ] 统一跑：`swift test --package-path Packages/Toolkit` 通过
