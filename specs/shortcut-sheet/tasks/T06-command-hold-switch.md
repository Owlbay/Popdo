# T06 长按 ⌘ 的开关

指派：opus　　依赖：T02、T05

背景：把 T02 的监听接到 T05 的按住显示上，开关放在「查快捷键」功能页，默认关（规格第 8 节）。

范围：

- 要改：`Plugins/Shortcuts/Map/`（清单、组件、设置区）；`Packages/Toolkit/Package.swift` 里 `ShortcutsMap` 的依赖加 `CommandHold`；`App/Composition/Shortcuts/Map+Registration.swift`；`Tests/ShortcutsMapTests/`、`AppTests/ShortcutMapTests.swift`；翻译表。
- 不许碰：`Services/CommandHold`（缺什么写进报告）、`App/Shell/ResumeDriver.swift`。
- 可参照：`Plugins/Mouse/Scroll/`（设置改了发 `sync`、在设置页请求授权）；`FilesComponent.wantsResume`（不需要时连实例都不建）；`LayoutComponent.activities`（「正在运行」页那一行）。
- 照画板：SheetSettings。

要点：

- 清单加 `resume`、`shortcuts.map.sync`（入口 `.resume`、`.settings`）、`background`、`storedData`；可选能力加 `.commandHold`。文字照规格第 8 节。
- 存储换成只有「长按 ⌘」一项；旧数据没有这一项读成关，不报错、不丢别的。
- 打开开关的次序：先存，再请求权限，再对齐。没给权限时开关仍开着，行下有原因和「去允许」；授权后自动生效。
- 关掉开关立刻撤掉订阅；正在显示的收起。
- 现有应用测试断言启动后没有实例（`ShortcutMapTests`、`ShortcutReasonTests`），默认关时必须仍然成立。
- 页上原有的「权限」一组不变。

完成标准：

- [ ] `swift test --package-path Packages/Toolkit --filter ShortcutsMapTests` 通过，包含规格验收标准里「开关默认关」一条，另有：三种授权状态下打开开关各一例；关掉后没有订阅
- [ ] `swift test --package-path Packages/Toolkit --filter ContractsTests` 通过
- [ ] `xcodebuild -scheme Popdo -destination 'platform=macOS,arch=arm64' test -only-testing:AppTests/全部快捷键接入` 通过，包含规格验收标准里写的三条
