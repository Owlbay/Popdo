# F22 正式的系统替身与数据位置只由应用传入

归属：底座　　指派：opus　　依赖：F21

背景：`Composition.init` 给偏好、数据目录、权限、全局键登记、钥匙串都备了正式的默认值，测试少传一个就会读写用户真实的东西。`AppTests/SearchTests` 的几处和 `AppTests/AppearanceTests` 的一处没传数据目录，已经落在真实目录上。

## 范围

- `App/Composition/Composition.swift`：去掉会碰到用户真实数据或系统登记的默认值，至少有 `defaults`、`dataFolder`、`permissions`、`registrar`、`secrets`、`focus`。`registrations`、`plugins` 是纯数据，保留默认。`isTargetCurrent` 只读，保留。
- `App/Shell/AppDelegate.swift`：正式值只在这里传。应用被测试当宿主启动时，也不得用正式值；先查现在是怎么避开的，没有避开就一并处理。
- 顺着 `Composition` 往下查：它与各登记文件里还有没有不经参数就直接用正式东西的地方（`SystemClipboard`、`SystemPasteboardFeed` 的通用剪贴板，`PreferenceVault`、`SystemPermissions` 的 `.standard`，联网会话，文件目录）。能让测试碰到的，按同一原则改成必须传；只在正式登记里用、测试一律换掉的，列进报告说明理由，不改。
- `Packages/Toolkit/Sources/Core/PluginRuntime/PreferenceVault.swift`：去掉 `defaults` 的默认值。
- `AppTests/`：补上替身。在 `AppTests/Support.swift` 里放一个测试用的构造入口，参数都有不碰真实系统的默认替身，各测试只写自己关心的；现有断言不改、不放松。

不改任何正式行为：装好的应用读写的位置、键名、钥匙串条目都与现在一样。

## 完成标准

- [ ] 少传任何一样正式值时编译不过，而不是悄悄用真的。
- [ ] 有一条用例或检查，能抓住 `App/` 里除 `AppDelegate` 外又出现的正式默认值。
- [ ] 正式启动所用的偏好域、数据目录、钥匙串服务名与改之前逐一相同，写进报告。
- [ ] 改到的测试套件都过。
