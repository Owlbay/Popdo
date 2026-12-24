# F01 契约增补

归属：框架　　指派：opus　　依赖：T05

照哪些画板：无

另注：只增不改。新字段排在构造器末位并带默认值，协议新增的要求都带默认实现，`contractVersion` 不升。声明照[框架扩展设计](../design/framework.md)附录 A 抄，那一份已经在包的副本里与 App、AppTests 的源码一起编译通过；名字、参数次序、默认值都不改。

背景：八个插件向框架提的需求合并成十三个扩展点（[框架扩展设计](../design/framework.md)第 2 节）。本卡只落声明与替身，不改路由、运行时与任何界面；做完后截图三个组件不改一行照常构建。

范围：`Sources/Core/Contracts/`（新文件 `Activity.swift`、`HostDialogs.swift`、`HostPlaces.swift`、`HostKeys.swift`、`Settings.swift`、`SearchSource.swift`、`KeyCombo+Text.swift`；`ChangeSignal.swift`、`Identifiers.swift`、`Manifest.swift`、`Component.swift`、`Invocation.swift`、`Hosting.swift`、`Ownership.swift`、`Catalog.swift`、`Content.swift` 的增补）、`Sources/TestSupport/`（`FakePrompts`、`FakeNotices`、`FakeReveal`、`FakeFiles`、`FakeShortcuts`、`FakePermissionGate`、`FakeDataFolder`、`Bench+HostServices.swift`，其中有 `Bench.settingsContext(for:)`）、`Tests/ContractsTests/`；`App/Shell/KeyComboText.swift` 搬进契约后删除。只改本卡负责的功能和登记，不改其他插件或组件的内部实现或放宽验收条件。参照[任务索引](README.md)。

需求范围：MOD-01、MOD-06、CTL-01、CTL-02、CTL-08、LIT-02、8.2、8.4 的契约部分。

完成标准（[功能需求文档](../spec.md) A30 A32）

- [ ] 设计附录 A 的全部声明落地：四个入口常量与 `EntryID.reserved`；`ComponentManifest` 的 `surfaces`、`isShared`、`resume`、`data`、`scopeTitles`、`optionalPermissions`、`sources`（构造器里就是这个次序）；`ActionDescriptor` 的 `failureTitle`、`entryTitles`、`prefersHold`、`staysInSelection`、`isToggle`；`Placement.section`；`Invocation.trigger`；`SessionStatus.clock`；`FailureCode.told`；`Holding.detail` 与 `more`；`Component.activities` 与 `wantsResume`；`ComponentHost.type(of:)`；`CommandCenter` 的 `activities` 与搜索四个方法（含 `liftSearch`）；`ChangeSignal` 的 `nonisolated init`；`Ledger.changes` 与 `hostLease()`；`Owner.onRevoke(_:)`；`Catalog.currentID(for:)` 与 `surfaces`；`ContentVersion.isClosed` 与 `sharesSource(with:)`。
- [ ] 六个宿主能力协议与钥匙、`DataFolder` 与 `.dataFolder`、`SettingsContext`、搜索来源的全部类型（条目类型叫 `SearchResult`）落地；每个协议在 `ToolkitTestSupport` 有只记录、可设答案的替身，`Bench` 可以按需接上，`Bench.settingsContext(for:)` 用这些替身造出一个上下文。
- [ ] 每个新的公开结构体都有显式 `public init`：`ContractsTests`（另一个模块）里把它们各构造一次。
- [ ] 一条测试用旧的构造器写法（不带任何新参数）造清单、动作、`Placement`、`Holding`、`SessionStatus`、`Invocation`，编译通过且新字段都是默认值。
- [ ] `KeyCombo` 的显示文字五个成员（含 `isNamedKey`）搬进契约并改成 `public` 后，快捷键页、菜单、搜索显示不变，原有测试通过；`AppTests` 里没有因为契约新类型而出现的重名歧义。
- [ ] `Ledger.changes` 在占用增减后于主线程发出，同一轮里多次增减只发一次；从后台线程放手不崩。
- [ ] `Owner.onRevoke`：作废时在主线程调用一次；订阅时已经作废则立即调用；凭据结束后不再调用；从后台线程作废不崩。`hostLease()` 的 `end` 调用后那个 Owner 作废，`Ledger.host` 不受影响。
- [ ] 保留入口：清单 `surfaces` 里写了 `.intake`、`.menu`、`.settings` 的组件登记后，这几项不在 `Catalog.surfaces` 与它的清单里，各记一条 `.reservedID` 冲突，组件与它的动作照常在目录里；`Catalog.Conflict.Reason` 不加值。
- [ ] `SettingsContext`：`service(_:)` 对偏好、数据目录、权限、快捷键、交接五把钥匙抛 `.missing`，其余转给传入的上下文；`perform` 对别的组件的动作抛 `.notAccepted`；`deliver` 之后发一次 `changes`，`takeArgument()` 取一次即清；`close()` 只调一次 `onClose`，可重复调用。
- [ ] 契约目标仍不导入本仓库任何别的目标；`DependencyTests` 通过。
- [ ] 本卡测试和宿主构建通过，记录系统版本、开关、权限、真实验证与未测范围。
