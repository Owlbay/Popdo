# T05 按住显示

指派：opus　　依赖：T04

背景：用户自己设的快捷键可以选「按住」：按住显示，松开收起，不收键盘（规格第 7 节）。T06 的长按 ⌘ 用的是同一种面板。

范围：

- 要改：`Plugins/Shortcuts/Map/` 的 `MapComponent`、`MapPanel`、`MapModel`、`MapView`；`Tests/ShortcutsMapTests/`；`AppTests/ShortcutMapTests.swift` 加接线用例。
- 不许碰：`Core/Hotkeys`、`Core/CommandRouting`、契约。
- 可参照：`Plugins/Speech/Dictation/DictationComponent.swift`（按住与松开怎样对应到同一次会话）。

要点：

- 组件里给一个「按住开始／结束」的入口，按住快捷键与 T06 都走它，不写两遍。
- `triggers` 加 `.hold`，`controls` 加 `.finish`，`prefersHold` 不写。按住时 `perform` 等到松开、取消或停用才返回；按一下照旧立刻返回，不留会话。
- `controls` 不为空会让动作算「持续动作」：核对菜单、「正在运行」、搜索里没有因此多出东西；有就写进报告，不改命令中心。
- 面板 `takesKeyboard` 为假；行不能点，可以滚动。
- 读完之前就松开：取消读取，不显示。松开、改绑、锁屏、停用四条路都要收起。

完成标准：

- [ ] `swift test --package-path Packages/Toolkit --filter ShortcutsMapTests` 通过，包含规格验收标准里「按住显示」一条，另有：读完前松开不显示；收键盘的整表开着时不叠第二张；停用时会话结束
- [ ] `xcodebuild -scheme Popdo -destination 'platform=macOS,arch=arm64' test -only-testing:AppTests/全部快捷键接入` 通过，包含：以前绑的键仍是「按一下」；改成「按住」后按下出现、松开收起（用假的登记器）
