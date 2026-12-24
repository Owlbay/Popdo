# F05 数据目录、分类与关着时的维护

归属：框架　　指派：sonnet　　依赖：F01、F03

照哪些画板：BaseSettingsData 的占用空间组（行本身归 T06）

另注：`DataVault` 现有的 `directory(for:)`、`bytes(of:)`、`erase(_:)` 不改。

背景：剪贴板历史、目录索引、录屏片段、长截图分块都要一个归自己的目录；T06 要按「内容、缓存、待恢复」三类分别显示与清除；剪贴板历史关着时仍要清到期项（[框架扩展设计](../design/framework.md) E3 的维护部分、E5）。

范围：`Sources/Core/PluginRuntime/DataVault.swift`、`App/Shell/System/SystemDataFolder.swift`（新）、`App/Shell/Maintenance.swift`（新）、`App/Composition/Host/Data+Registration.swift` 及相应测试。只改本卡负责的功能和登记，不改其他插件或组件的内部实现或放宽验收条件。参照[任务索引](README.md)。

需求范围：8.4、HIS-08、FIL-07、SES-05、MOD-01。

完成标准（[功能需求文档](../spec.md) A24 A31）

- [ ] `.dataFolder` 按 Owner 发放；实现由组件编号与 Owner 两个参数构造（`SystemDataFolder(vault:component:owner:)`），`url(_:)` 得到 `Data/<组件编号>/<类>/`，按需创建，权限 0700；Owner 作废后抛 `.disabled`。
- [ ] `DataVault` 照设计附录 B 加四个方法：`directory(for:kind:)`、`existingDirectory(for:kind:)`（不创建）、`usage(of:) -> [DataClass: Int]`（硬链接只计一次，口径与现有 `bytes(of:)` 一致；没有 `data` 声明的旧组件整个目录记在 `.content` 下）、`erase(_:kind:)`。现有 `bytes(of:) -> Int` 不动。
- [ ] `recovery` 的保护在 `DataVault` 里：现有的整目录 `erase(_:)` 之后 `recovery/` 里的文件原样都在，其余各类已清；`erase(_:kind: .recovery)` 抛 `.notAccepted`。
- [ ] 清除流程本身（先停实例、再删、要不要重开）不在本卡，归 F06；「调用时该组件没有实例」仍是调用方的前提，照 `DataVault` 现有注释。
- [ ] 维护：启动完成、系统唤醒、日期变更时，对运行状态是 `.off`（开关关着、没有实例、不在停止中）且该类目录存在的组件调用它登记的 `maintenance`；开着时不调，开着却没有实例时也不调；全程没有定时器（用系统的日期变更通知）；调用期间与之后都没有创建该组件的实例。上下文向 `Composition` 的工厂要（F06 接上真实的），本卡的测试用 `Bench.settingsContext(for:)`。
- [ ] 维护与开启、清数据互斥：`Maintenance.settle(_:)` 取消这些组件正在进行的维护并等它结束，最多等 5 秒，超时返回假。测试：维护进行到一半时调 `settle`，返回时维护的闭包已经退出、没有再删任何文件；闭包不响应取消时 5 秒后返回假。
- [ ] 测试都在临时目录里做，不碰真实的应用支持目录。
- [ ] 本卡测试和宿主构建通过，记录系统版本、开关、权限、真实验证与未测范围。
