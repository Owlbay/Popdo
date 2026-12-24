# F05 数据目录、分类与关着时的维护

归属：框架　　指派：sonnet　　依赖：F01、F03

照哪些画板：BaseSettingsData 的占用空间组（行本身归 T06）

另注：`DataVault` 现有的 `directory(for:)`、`bytes(of:)`、`erase(_:)` 不改。

背景：剪贴板历史、目录索引、录屏片段、长截图分块都要一个归自己的目录；T06 要按「内容、缓存、待恢复」三类分别显示与清除；剪贴板历史关着时仍要清到期项（[框架扩展设计](../design/framework.md) E3 的维护部分、E5）。

范围：`Sources/Core/PluginRuntime/DataVault.swift`、`App/Shell/System/SystemDataFolder.swift`（新）、`App/Shell/Maintenance.swift`（新）、`App/Composition/Host/Data+Registration.swift` 及相应测试。只改本卡负责的功能和登记，不改其他插件或组件的内部实现或放宽验收条件。参照[任务索引](README.md)。

需求范围：8.4、HIS-08、FIL-07、SES-05、MOD-01。

完成标准（[功能需求文档](../spec.md) A24 A31）

- [ ] `.dataFolder` 按 Owner 发放；`url(_:)` 得到 `Data/<组件编号>/<类>/`，按需创建，权限 0700；组件停用后抛 `.disabled`。
- [ ] `DataVault` 能按类给出目录、按类量大小（硬链接只计一次，口径与现有 `bytes(of:)` 一致）、按类清除；清除 `content` 或 `cache` 不碰 `recovery`。
- [ ] 清除 `cache` 类：先停干净，再删，再按原来的开关重新开启；清除 `content` 类后组件保持关闭（现有行为）。
- [ ] 维护：启动完成、系统唤醒、日期变更时，对关着且该类目录存在的组件调用它登记的 `maintenance`；组件开着时不调；全程没有定时器（用系统的日期变更通知）；调用期间与之后都没有创建该组件的实例。
- [ ] 测试都在临时目录里做，不碰真实的应用支持目录。
- [ ] 本卡测试和宿主构建通过，记录系统版本、开关、权限、真实验证与未测范围。
