# F06 设置区、开启前确认与设置定位

归属：框架　　指派：opus　　依赖：F01、F02、F03

照哪些画板：BaseSettingsSearch、ClipSettings、ClipFirst、LangSetOcr、LangSetTrans、MicSettings、RecSettings、WinSetLayout、BasePluginStates

另注：功能页现有的开关、键帽、权限警告条不变。本卡的测试只造模型，不显示窗口。

背景：八个插件都要在功能页里放自己的设置；剪贴板历史与窗口布局要在开启前先问一句；各处的「去修改」「去开启」「去允许」「服务设置…」要能到设置里的某一行（[框架扩展设计](../design/framework.md) E6 的 `.reveal`、E7，E2 与 E8 在功能页上的显示）。

范围：`App/Settings/`（功能页、侧栏、设置窗）、`App/PluginCenter/PluginCenterModel.swift`、`App/Shell/HostComponent.swift`（`Shell` 加定位）、`App/Shell/System/SettingsReveal.swift`（新）、`App/Composition/Host/Settings+Registration.swift`、`Composition.swift` 的接线（不超过五行）及相应测试。只改本卡负责的功能和登记，不改其他插件或组件的内部实现或放宽验收条件。参照[任务索引](README.md)。

需求范围：PLG-01 至 PLG-06、MOD-01、MOD-03、CTL-02、8.2。

完成标准（[功能需求文档](../spec.md) A30 A32 A36）

- [ ] 登记的设置区按 `below`、`trailing`、`page` 三种位置出现在所属功能页；组件关着时照常显示；页面不可见时没有任何订阅。
- [ ] 打开、切换、关闭设置窗的全过程里，没有因为设置区而创建任何组件实例（用计数的测试组件断言）。
- [ ] `SettingsContext`：偏好可读写；`perform` 以 `.settings` 入口发起并把失败抛回、不弹宿主提示；`service(_:)` 只放行本组件清单里声明的能力；设置窗关闭后宿主名下因设置区产生的占用为零。
- [ ] 功能页开关、功能总页、`RevealTarget.component` 的「去开启」在开启前都先调 `beforeEnable`，返回假时开关不动、不写 `SwitchBook`；没有登记的组件行为不变。
- [ ] `.reveal` 的每一种目标都到位：功能页及其页内锚点与参数、组件行、快捷键页、权限行、服务页、正在运行、通用；目标页还没交付时只打开设置窗，不报错。`RevealTarget.shortcut`、`.keyPreset` 的页内部分由 F09 接。
- [ ] 公共部分没有组件行，它的动作排在组件卡之前；首次打开与功能总页的组件计数不含它。
- [ ] 「需要处理」按「问过仍没给的（动作权限 ∪ 清单权限）− 可选权限」计算；截图功能的现有结果不变。
- [ ] 设置区里的 `ShortcutCap` 显示的是与快捷键页同一份绑定与冲突文字，在其中改键等同在快捷键页改（CTL-02）。
- [ ] 本卡测试和宿主构建通过，记录系统版本、开关、权限、真实验证与未测范围。
