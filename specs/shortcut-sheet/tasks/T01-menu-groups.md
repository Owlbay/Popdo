# T01 菜单多读子菜单与可不可用

指派：opus　　依赖：无

背景：整表按子菜单分组、把不能用的变灰（规格第 2 节）。现在 `MenuKey` 只记顶层菜单，也没读可不可用。这张卡只补数据，界面不变。

范围：

- 要改：`Packages/Toolkit/Sources/Services/MenuKeys/`、`Packages/Toolkit/Sources/Services/KeyDirectory/`，以及 `Tests/MenuKeysTests`、`Tests/KeyDirectoryTests`；`Tests/ShortcutsMapTests/Desk.swift`、`AppTests` 里实现了 `KeyDirectoryService` 的替身跟着补参数。
- 不许碰：`Plugins/Shortcuts/Map` 的界面与模型，`SystemKeys`，契约。
- 可参照：`AccessibilityMenus.read` 现有的批量取值；`FakeMenus` 里假菜单的写法。

要点：

- 新字段都给默认值，现有调用处不用改。
- `kAXEnabledAttribute` 加进同一次 `AXUIElementCopyMultipleAttributeValues`，不另起调用。「没等到回应才算没读出来」的规则不变；没给这一项算可用。
- `adding(…within:)` 加预算参数；原来不带预算的写法保留，仍是 1.5 秒。
- 读第三方应用的规矩不变：每次调用只读一遍，不缓存，不写日志。
- 不对真实应用运行，不请求权限。

完成标准：

- [ ] `swift test --package-path Packages/Toolkit --filter MenuKeysTests` 通过，包含规格验收标准里这一项写的各条，另有三层子菜单一例、与上级同名的一例
- [ ] `swift test --package-path Packages/Toolkit --filter KeyDirectoryTests` 通过，原有用例不删不改断言（编号的拼法除外）
- [ ] `swift test --package-path Packages/Toolkit --filter ShortcutsMapTests` 通过
