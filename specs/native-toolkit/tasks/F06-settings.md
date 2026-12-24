# F06 设置区、开启前确认与设置定位

归属：框架　　指派：opus　　依赖：F01、F02、F03、F04、F05、F07、F08、F09

照哪些画板：BaseSettingsSearch、ClipSettings、ClipFirst、LangSetOcr、LangSetTrans、MicSettings、RecSettings、WinSetLayout、BasePluginStates

另注：功能页现有的开关、键帽、权限警告条不变。本卡的测试只造模型，不显示窗口。

背景：八个插件都要在功能页里放自己的设置；剪贴板历史与窗口布局要在开启前先问一句；各处的「去修改」「去开启」「去允许」「服务设置…」要能到设置里的某一行（[框架扩展设计](../design/framework.md) E6 的 `.reveal`、E7，E2 与 E8 在功能页上的显示）。

范围：`App/Settings/`（功能页、侧栏、设置窗）、`App/PluginCenter/PluginCenterModel.swift`、`App/Shell/HostComponent.swift`（`Shell` 加定位）、`App/Shell/System/SettingsReveal.swift`（新）、`App/Composition/Host/Settings+Registration.swift`、`Composition.swift` 的接线（不超过五行）及相应测试。只改本卡负责的功能和登记，不改其他插件或组件的内部实现或放宽验收条件。参照[任务索引](README.md)。

需求范围：PLG-01 至 PLG-06、MOD-01、MOD-03、CTL-02、8.2。

完成标准（[功能需求文档](../spec.md) A30 A32 A36）

- [ ] 登记的设置区按 `below`、`trailing`、`page` 三种位置出现在所属功能页；组件关着时照常显示；页面不可见时没有任何订阅。
- [ ] 打开、切换、关闭设置窗的全过程里，没有因为设置区而创建任何组件实例（用计数的测试组件断言）。
- [ ] `SettingsContext`：每造一个就领一段宿主租约，页面不可见、设置窗关闭、确认或维护结束时 `close()`。偏好可读写；`perform` 以 `.settings` 入口发起并把失败抛回、不弹宿主提示；`service(_:)` 只放行本组件清单里声明的共享能力；`close()` 之后宿主名下因设置区产生的占用为零，凭之前领到的门面再调用抛 `.disabled`。
- [ ] 上下文里按组件的几样是被设置组件的，不是宿主的：`permissions` 放行的是该组件清单里的权限（清单里没有的抛 `.notAccepted`），`shortcuts.isOwnPaused` 暂停的是该组件的键，`folder(_:)` 给的是该组件的目录，`preferences` 读写的是该组件的偏好。
- [ ] 设置窗已经停在某个功能页时再来一次 `.feature(同一页, argument:)`，那一块设置区收到 `changes` 并能 `takeArgument()` 取到新参数，不重建视图。
- [ ] 开启只有一个入口：功能页的组件开关与整功能开关、功能总页、首次打开窗、搜索里未开启功能的「去开启」都经 `PluginCenterModel` 的同一个方法——先 `Maintenance.settle`（返回假则这次不开并提示），再逐个调 `beforeEnable`，返回假的那个不开、不写 `SwitchBook`，其余照开；没有登记的组件行为不变。有一条测试逐个走这五条路，断言都调到了 `beforeEnable`。`RevealTarget.component` 只定位到组件行，不开启。
- [ ] 清除与重置：清 `cache` 类与重置偏好用 `PluginRuntime.stop(_:)` 停实例、做完后让恢复驱动再走一遍，开关不动；清 `content` 类照现有流程（组件保持关闭）；对公共部分做这两件事同样生效（现在是空操作）。
- [ ] 公共部分释放失败时，原因显示在所属功能页的页头并带「重试」。
- [ ] `.reveal` 的每一种目标都到位：功能页及其页内锚点与参数、组件行、快捷键页、权限行、服务页、正在运行、通用；目标页还没交付时只打开设置窗，不报错。`RevealTarget.shortcut`、`.keyPreset` 切到快捷键页后调 F09 在页面模型上给的两个方法。`RevealTarget.permission` 的两种去处（没问过先说明再请求、问过没给打开系统设置）整个在本卡，说明窗与请求用 F08 的；它不带组件，说明窗写的用途就是「权限与数据」页里这个权限那一行的用途。功能页上可选权限的三态行由各功能用设置区自己画，本卡不通用地画一份。
- [ ] 设置里「快捷键」页的编号由 `shortcuts` 改成 `hotkeys`：插件「查快捷键」的编号也是 `shortcuts`，功能页拿插件编号当页面编号，两页会撞。`Composition.generalPages` 与测试里写死的编号同步，`present("hotkeys")` 到快捷键页。
- [ ] 公共部分没有组件行，它的动作排在组件卡之前；首次打开与功能总页的组件计数不含它。
- [ ] 「需要处理」按「问过仍没给的：动作权限 ∪（清单权限 − 可选权限）」计算，同一个权限既必需又可选时按必需算；「权限与数据」页与侧栏用同一个算法，一种权限只被当作可选用到时，哪一态都不算需要处理（现在 `PermissionsDataModel.needsAttention` 只看「问过没给」）。截图功能的现有结果不变。
- [ ] 本卡给 `ShortcutCap` 与 `TriggerPicker` 的环境值提供者：设置区里的 `ShortcutCap` 显示的是与快捷键页同一份绑定与冲突文字，在其中改键等同在快捷键页改（CTL-02）；`TriggerPicker` 只对两种触发都支持的动作显示，改的是同一个绑定的 `hold`（现成的 `ShortcutModel.setHold`），快捷键页的键帽菜单随之变化。
- [ ] 本卡测试和宿主构建通过，记录系统版本、开关、权限、真实验证与未测范围。
