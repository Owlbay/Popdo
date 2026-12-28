# P04 接进应用

指派：sonnet　　依赖：P03

背景：登记之后用户才看得到。做完这张，短语就能用了。

范围：

- 新建：`App/Composition/Phrases/PhrasesList+Registration.swift`、`AppTests/PhrasesWiringTests.swift`（套件「常用短语装配」）。
- 要改：`App/Composition/Plugins.swift`（登记与 `pluginHeaders`）；`App/Shell/Categories.swift`（归「查找」）；`AppWords/Localizable.xcstrings`；写死了功能清单或条数的地方：`AppTests/{DeliveryTests,OnboardingTests,RegistrationTests,ShortcutTests}.swift`、`Packages/Toolkit/Tests/ReleaseMatrix/MatrixTests.swift`、`Packages/Toolkit/Tests/StageCheck/Inventory.swift`、`scripts/stage-reports/combos.json`。
- 不许碰：`App/Shell/Search`；`Packages/Toolkit/Sources` 里除 `AppWords` 以外的。
- 参照：`App/Composition/Shortcuts/Map+Registration.swift`；只加一个功能的提交 `c358976`（鼠标）。

要点：

- 照规格第 2 节的编号、次序、图标。
- 「清除」「重置设置」用宿主现成的流程，不另写。

完成标准：

- [ ] 应用测试 `-only-testing:AppTests/常用短语装配 -only-testing:AppTests/登记骨架 -only-testing:AppTests/用途选择 -only-testing:AppTests/分层菜单 -only-testing:AppTests/菜单按声明生成 -only-testing:AppTests/组件的搜索来源` 通过，`DeliveryTests.swift` 里的套件也通过
- [ ] 「常用短语装配」里各有测试：新装时是开的；只有「剪贴板历史关着」的旧开关记录，升级后是开的；刚打开面板没有实例；从面板搜到、回车后剪贴板逐字相同；关掉就搜不到，再开还在；重置设置后短语还在；清除后目录是空的
- [ ] 偏好与日志里搜不到测试短语的内容
- [ ] 改到的旧断言在汇报里逐条列出
