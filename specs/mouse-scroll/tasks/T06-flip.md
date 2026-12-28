# T06 只反转：从登记到开关整条链

指派：opus　　依赖：T05

背景：第一个能用的版本：打开「鼠标」，滚轮方向反过来，触控板不变。组件一登记，编号清单与几处计数当场对不上，所以清单、计数、测试都在这张卡里一起改。

范围：

- 要改
  - 新建 `Packages/Toolkit/Sources/Plugins/Mouse/Scroll/`（模块 `MouseScroll`）、`Packages/Toolkit/Tests/MouseScrollTests/`；`Package.swift` 加组件与测试目标。
  - 新建 `App/Composition/Mouse/MouseScroll+Registration.swift`，登记名 `.mouseScroll`。**文件名不能叫 `Scroll+Registration.swift`，登记名不能叫 `.scroll`**，长截图已经用了。`Plugins.swift` 加登记与插件头。
  - `Verification/StageReports/combos.json`：组件行 `mouse.scroll`，标题「鼠标 · 滚动」，默认关，模块 `MouseScroll`，排在 `windows.layout` 与 `shortcuts.map` 之间；阶段照 `shortcuts.map` 的先例写。
  - `Packages/Toolkit/Tests/ReleaseMatrix/MatrixTests.swift`：16 个组件改 17，9 个插件改 10，「8 开 8 关」改「8 开 9 关」，函数名与注释一起改。
  - `AppTests/DeliveryTests.swift`：清单加 `mouse.scroll mouse off MouseScroll`，次序同 `combos.json`；`launch()` 里把滚动事件服务换成替身，**不能让测试装上真的拦截器**。
  - `AppTests/RegistrationTests.swift`：用例「九个功能的次序与类别」改名「十个功能的次序与类别」，标题在「窗口」与「查快捷键」之间加「鼠标」，次序加 85，类别那一行对应位置是 `nil`，注释改成「除了鼠标都归了类，它用功能名自成一组」。
  - `AppTests/ShortcutTests.swift`：用例「正式的登记里动作一个不少_都归进规格的类别…」的组名清单在「窗口」与「其他」之间加「鼠标」，注释说明它是没有映射的功能。
  - 新建 `AppTests/MouseScrollTests.swift`，套件名「鼠标滚动接入」，不带 `.ownsScreen`。
- 不许碰：`Services/ScrollEvents` 的断开与看护（发现问题停下报告）；`Categories.swift`（规格定了不归类）；`StatusMenu.swift`、`ActivitySnapshot.swift`；`CommandRouter`；首次使用的用途选择与推荐配置。
- 可参照：`Plugins/Windows/Layout` 的清单、`windows.sync` 恢复动作、`alignSnap()`（设置、授权、占用一变就对齐一次）、`LayoutSettings` 逐项解码。

要点：

- 组件只有一个「对齐」函数：看开关、设置、授权、是否暂停，决定该不该有会话。所有变化都走它。
- 动作照规格第 9 节。这张卡做 `toggle`、`sync`、`restart`、`openSettings` 四个，`continue` 留给 T10。五个都**不写 `permissions`**，照 `windows.panel`；组件清单的 `permissions` 里仍写用途，缺权限提示靠它；要写用途的是 `.accessibility`，不新增权限。
- `toggle` 按用户看到的勾走，写法照 `LayoutComponent` 的 `toggleSnap(from:)`：打着勾就暂停，不看授权、不请求；没打勾就取消暂停并重新开始，没授权在这时用 `PermissionGate.request` 请求。用户没给时不抛 `.needsPermission`。
- 可用性只看「反转和平滑是不是都关着」，**不照抄** `LayoutComponent.availability` 里「问过没给就不可用」那一句。
- 「打开系统设置」：在 `MouseScroll` 模块里定义能力，由 `MouseScroll+Registration.swift` 登记，里面直接调 `app.permissions.openSettings(…)`，照 `.captureProbe` 的写法。不走 `reveal`。
- 活动照规格第 9 节的表。这张卡里没有平滑，`animate` 一律为假；做正常、`refused`、`failed` 三行与没有活动的三行，与平滑有关的留给 T08、T10。
- 设置数据一次把字段定全（反转、平滑、速度、时长、排除、暂停、问过没有、没有正常退出的次数），后面的卡不用迁移。没有「平滑」一项按关处理。
- 设置区先只有「反转方向」一行开关，加上规格第 10 节页顶那一行（没授权、`refused`、`failed`、已暂停、两项都关），用现有控件，T09 换成整页。登记设置区时在 `actions` 里写上 `mouse.scroll.toggle`，「调整鼠标滚动」那一行和键帽由设置区自己摆，否则框架会把它排到页顶那一行之前。功能总开关关着时照现有功能页的通用写法，不另做。
- 首次打开这时只有一种用法：直接请求授权并打开反转，不出单选；「问过没有」保持没问过，T08 才会问。已经在用反转的人那时不再问，保持只反转。
- 请求授权只在打开时、从停着的状态点开时与点「去允许」时。恢复动作不请求、不弹窗。
- `refused` 单独一行文字，不归进缺权限。只放行了部分应用时，活动文字是「要对全部应用放行」，按钮同样是「打开系统设置」；页顶那一行用规格第 8 节并成一行的写法。这时宿主的 `isGranted` 为真，不要去改它；收到 `PermissionGate.changes` 就对齐一次，不比较授权前后的值，否则用户改成全部应用后不会恢复。
- 应用快照（pid → 应用）照规格第 2 节，观察 `NSWorkspace.runningApplications`，不用启动、退出通知。放在组件还是服务由实现定，但回调里只能读内存；「查不到」也要记下。
- 关闭组件、退出应用、数据清除各走一遍 `cancel()` 与 `finish()`，账本为空。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(MouseScrollTests|ScrollEventsTests|ContractsTests|ReleaseMatrix)\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/鼠标滚动接入 -only-testing:AppTests/交付清单 -only-testing:AppTests/登记骨架 -only-testing:AppTests/快捷键分组` 通过，至少包含：默认关，关着时没调用过 `begin`；打开后有一个会话；菜单里点一下暂停、再点恢复，「反转方向」的设置没变；重启后按上次的样子恢复且没有请求授权；没授权时显示现有的缺权限写法，菜单里那一行还在；会话开着时授权被撤，点一下菜单能暂停，而且没有请求授权；停着又没授权时点一下，请求了一次；`isGranted` 为真、状态 `refused` 时，点「打开系统设置」真的调用了 `openSettings`，菜单不打勾；`isGranted` 为真、服务报 `refused(partial)` 时，活动写「要对全部应用放行」、页顶写并成一行的那句，都有「打开系统设置」，点了真的调用 `openSettings`，没有出现「去允许」，之后服务改答全部、`changes` 来一次就恢复运行；反转关着时菜单里没有这一行
- [ ] 组件关掉后 `finish()` 返回「没完」时，界面报「释放失败」，重试成功后消失
- [ ] 按 `Verification/StageReports/README.md` 的 `cut --without MouseScroll --into <目录>` 裁一份能编译，服务的登记文件还在
- [ ] `-only-testing:AppTests/分层菜单 -only-testing:AppTests/菜单按声明生成` 通过；功能页、权限与数据两个要屏幕的套件：通过，或退出码 75 并写明待补
