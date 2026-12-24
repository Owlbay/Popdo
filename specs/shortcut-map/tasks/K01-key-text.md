# K01 键帽文字搬进包内，加地球仪键

指派：sonnet　　依赖：无

背景：把一个 `KeyCombo` 写成「⌃⌘S」、念成「Control Command S」、判断查找词是不是在写它，这些现在都在应用层，包内的组件用不了。新面板要显示键帽、要按键反查，所以先把它搬进包内（规格第 9 节 F1）。另外系统快捷键和菜单键里有带地球仪键（🌐）的组合，契约里的 `KeyCombo` 只有四个修饰键、装不下，这张卡加一个带地球仪位的键类型（规格第 10 节「地球仪键怎么认」、决策 21）。原有的行为一处不改。

范围：

- 要改
  - 新建 `Packages/Toolkit/Sources/Services/KeyText/`：把 `App/Shell/KeyComboText.swift` 整个搬进来，对外的成员改成 `public`。
  - `App/ShortcutSettings/ShortcutModel.swift` 末尾的 `extension KeyCombo { func matches(_:) }` 也搬进来。把里面「把查找词拆成修饰键和主键」这一步单独做成一个可以拿到结果的类型（查找词里写了哪些修饰键、写没写地球仪键、主键叫什么、有没有写全），`matches` 改用它，结果与现在逐例相同。
  - 新增 `Keystroke`：一个 `KeyCombo` 加一位「带不带地球仪键」，`Hashable`。带与不带是两个不相等的值。给它显示文字（地球仪键写在最前：「🌐⌃F」）、念法（「地球仪 Control F」）和「查找词写的恰好是这个键」的判断（修饰键相等而不是包含，地球仪位也要相等）。
  - 删除 `App/Shell/KeyComboText.swift`；应用层用到这些成员的文件加 `import KeyText`（`grep -rln "displayText\|spokenText\|searchNames\|\.matches(" App` 列出来的那些）。
  - 新建 `Packages/Toolkit/Tests/KeyTextTests/`：现有应用测试里针对显示文字和 `matches` 的例子各抄一份到这里，再补下面「完成标准」里的例子。
- 主会话先在 `Package.swift` 加好：`service("KeyText")`，产品 `Toolkit` 的目标里加 `"KeyText"`，`tests("KeyTextTests", ["KeyText"])`。
- 不许碰：`Core/Contracts`（`KeyCombo` 的定义不动，不给它的修饰键加位）、`Core/Hotkeys`、`App/ShortcutSettings/ShortcutModel.swift` 里除末尾那段扩展以外的部分。
- 可参照：`Packages/Toolkit/Sources/Services/Selection/` 的目标写法；`DependencyTests.swift` 里服务层的规则（只许导入 `Contracts`、`Look` 和别的服务）。

要点：

- 放在服务层而不是共享层：依赖检查只许服务导入服务，放共享层别的服务就用不了它。
- 显示文字依赖当前键盘布局，保持 `@MainActor`。
- 查找词里地球仪键认四种写法：「fn」「globe」「地球仪」「🌐」。没写它们时，现有 `matches` 的结果不变。
- 「写全了」的意思：有主键，并且带了修饰键，或主键本身是有名字的键（回车、F5、方向键）。只写「⌃⌘」不算写全；单个字母不算（它更可能是在按名称找）。
- `KeyCombo` 现有的显示、念法、修饰键次序都不改。行为有任何变化都算这张卡没做对。

完成标准（「通过」的定义见 [README](README.md)：要真的跑了测试）：

- [ ] `swift test --package-path Packages/Toolkit --filter KeyTextTests` 通过，至少包含：原有例子全部照旧；写「⌘S」时 ⌘S 恰好相等、⌃⌘S 不相等；只写「⌃⌘」不算写全；「cmd f」写全了、是 ⌘F，「cmd f5」是 ⌘F5；「ctrl d」是 ⌃D，「ctrl delete」是 ⌃⌫；🌐⌃↓ 与 ⌃↓ 不相等，🌐F 与 F 不相等；🌐⌃F 显示成「🌐⌃F」；「fn f」「globe f」「地球仪 f」「🌐F」都认作 🌐F，且不认作 F
- [ ] `swift test --package-path Packages/Toolkit --filter DependencyTests` 通过
- [ ] `test ! -e App/Shell/KeyComboText.swift` 成功
- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' build-for-testing` 成功
- [ ] 统一跑（主会话，用户离开时）：`xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test -only-testing:AppTests/快捷键设置 -only-testing:AppTests/固定按键 -only-testing:AppTests/分层菜单 -only-testing:AppTests/搜索规则 -only-testing:AppTests/搜索面板` 通过（应用层行为没变）
