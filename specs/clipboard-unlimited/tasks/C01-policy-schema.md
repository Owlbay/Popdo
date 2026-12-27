# C01 保存策略、偏好版本 2、库版本 2

指派：opus　　依赖：无

背景：后面所有卡都建立在这份策略上。最要紧的是不丢数据：用户电脑上已有真实历史（规格第 2、3、4、5 节）。

范围：

- 要改：`Packages/Toolkit/Sources/Plugins/Clipboard/History/` 的 `HistorySettings.swift`、`Store/Quota.swift`、`Store/Schema.swift`、`Store/HistoryStore.swift`、`Settings/HistoryDesk.swift`、`HistoryComponent.swift`（清单的 `settingsVersion` 与用到上限的地方），以及因类型变化必须跟着改的调用处；两个包测试目标；应用测试里写死 `version: 1` 读写本组件偏好的五处（`OnboardingTests`、`CaptureHistoryTests`、`ClipboardHistoryTests` 各一处，`ClipboardHistoryWiringTests` 两处），改成取清单里的 `settingsVersion`；直接构造 `Quota.Limits` 的 `DeliveryTests` 等处。
- 不许碰：公共契约、`PreferenceVault`、别的组件。界面这张卡不加新档位，现有三个选择器照旧能用（改时间等于四种类型一起改）。
- 可参照：`Core/PluginRuntime/PreferenceVault.swift` 的 `load(migrate:)`；`Store/Schema.swift` 现有的建表写法；`StoreTests.swift` 里「写到哪一步失败都退回原样」「坏掉或更新版本的库打不开也不动它」。

要点：

- 存盘值、缺项、越界怎么读，照规格第 4 节的表，偏好与库里的策略表同一套读法。
- 旧偏好的迁移必须保住同意时间、暂停、不记录名单。现在的 `HistoryDesk.load` 遇到旧版本直接抛错。
- 开库时把偏好里的策略交给存储，只在建库和 1 升 2 时用；库里已有策略时以库里的为准，写回偏好，并让实例与设置区看到的都是它。规格第 3 节的表逐行要有测试。
- 现在的 `load` 用 `try?` 把「没有」和「读不出来」都变成默认值，升级时要能分开看出偏好可不可信（规格第 5 节）。
- 先升库再写版本 2 的偏好（规格第 4 节）。改名单这类原来不必等库的设置，遇到版本 1 的库也要先升。
- `HistoryDesk.settings()` 现在是同步读偏好的；关着而库里另有策略时，设置区在第一次统计回来后换成库里的，之前不能让用户基于错的值改设置。
- 改策略：先写库再写偏好。原来「删不成就退回原来的上限」改成规格第 8 节的说法：策略写进库就算生效，删除可以接着做。写不进库则什么都不改。
- 开启次序改成先开始记录、再在后台清到期（规格第 5 节末）。这张卡先把次序调好，分批与整库重写归 C02。
- 新库先设 `auto_vacuum` 再设 WAL；现在 `Schema.prepare` 是先设 WAL。
- 「配额」套件里越界收敛那条断言（条数 -1、容量 9999）与新规则冲突，按规格第 4 节改成 500 条与 5 GB。
- `ClipboardHistoryTests` 里要有一份用版本 1 的建表语句造出来的库做升级测试，建表语句抄进测试，不引用将来会变的代码。

完成标准：

- [ ] 规格 U01（整库重写那条除外）、U02、U03（确认部分除外）与 U04 前两条的测试通过：`pkgtest.sh <目录> --filter '^ClipboardHistoryTests\.'`
- [ ] `pkgtest.sh <目录> --filter '^ClipboardHistoryComponentTests\.'`、应用测试「剪贴板历史装配」「截图进历史」「用途选择」「交付清单」通过
