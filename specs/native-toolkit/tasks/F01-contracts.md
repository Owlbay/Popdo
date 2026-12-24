# F01 契约增补

归属：框架　　指派：opus　　依赖：T05

照哪些画板：无

另注：只增不改。新字段排在构造器末位并带默认值，协议新增的要求都带默认实现，`contractVersion` 不升。

背景：八个插件向框架提的需求合并成十三个扩展点（[框架扩展设计](../design/framework.md)第 2 节）。本卡只落声明与替身，不改路由、运行时与任何界面；做完后截图三个组件不改一行照常构建。

范围：`Sources/Core/Contracts/`（新文件 `Activity.swift`、`HostDialogs.swift`、`HostPlaces.swift`、`HostKeys.swift`、`Settings.swift`、`SearchSource.swift`、`KeyCombo+Text.swift`；`Identifiers.swift`、`Manifest.swift`、`Component.swift`、`Invocation.swift`、`Hosting.swift`、`Ownership.swift`、`Catalog.swift`、`Content.swift` 的增补）、`Sources/TestSupport/`（`FakePrompts`、`FakeNotices`、`FakeReveal`、`FakeFiles`、`FakeShortcuts`、`FakePermissionGate`、`FakeDataFolder`、`Bench+HostServices.swift`）、`Tests/ContractsTests/`；`App/Shell/KeyComboText.swift` 搬进契约后删除。只改本卡负责的功能和登记，不改其他插件或组件的内部实现或放宽验收条件。参照[任务索引](README.md)。

需求范围：MOD-01、MOD-06、CTL-01、CTL-02、CTL-08、LIT-02、8.2、8.4 的契约部分。

完成标准（[功能需求文档](../spec.md) A30 A32）

- [ ] 设计第 2 节 E1 至 E11 的全部声明落地：四个入口常量；`ComponentManifest` 的 `surfaces`、`isShared`、`resume`、`data`、`scopeTitles`、`optionalPermissions`、`sources`；`ActionDescriptor` 的 `failureTitle`、`entryTitles`、`prefersHold`、`staysInSelection`；`Invocation.trigger`；`SessionStatus.clock`；`FailureCode.told`；`Holding.detail` 与 `more`；`Component.activities` 与 `wantsResume`；`CommandCenter` 的 `activities` 与搜索三个方法；`Ledger.changes`；`Catalog.currentID(for:)`；`ContentVersion.isClosed` 与 `sharesSource(with:)`。
- [ ] 六个宿主能力协议与钥匙、`DataFolder` 与 `.dataFolder`、`SettingsContext` 落地；每个协议在 `ToolkitTestSupport` 有只记录、可设答案的替身，`Bench` 可以按需接上。
- [ ] 一条测试用旧的构造器写法（不带任何新参数）造清单、动作、`Holding`、`SessionStatus`，编译通过且新字段都是默认值。
- [ ] `KeyCombo` 的显示文字搬进契约后，快捷键页、菜单、搜索显示不变，原有测试通过。
- [ ] `Ledger.changes` 在占用增减后于主线程发出，同一轮里多次增减只发一次；从后台线程放手不崩。
- [ ] 契约目标仍不导入本仓库任何别的目标；`DependencyTests` 通过。
- [ ] 本卡测试和宿主构建通过，记录系统版本、开关、权限、真实验证与未测范围。
