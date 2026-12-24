# F09 快捷键扩展与目标窗口

归属：框架　　指派：opus　　依赖：F01、F02、F03

照哪些画板：BaseKeys、BaseKeysFixed、WinSetLayout、WinSetPreset、WinSearch、MicSettings 的按键方式

另注：改键仍只在「设置 → 快捷键」一处。没有任何组件能绑键或读别人的偏好。测试用内存里的 `FakeRegistrar`，不向系统注册真键。

背景：窗口布局要「按下那一刻的前台窗口」、要按组件暂停全局键；听写要新绑定默认按住、要知道是按住还是点按、要读自己的键；「全部快捷键」要重新核对与暂停全局键（[框架扩展设计](../design/framework.md) E6 的 `.shortcuts`、E9）。

范围：`Sources/Core/Hotkeys/HotkeyCenter.swift`、`Sources/Services/StillCapture/FrontWindow.swift`（新）、`App/ShortcutSettings/`、`App/Shell/System/SystemShortcuts.swift`（新）、`App/Composition/Host/Shortcuts+Registration.swift`、`Composition.swift` 的接线（不超过五行）及相应测试。只改本卡负责的功能和登记，不改其他插件或组件的内部实现或放宽验收条件。参照[任务索引](README.md)。

需求范围：KEY-01 至 KEY-04、CTL-01 至 CTL-03、WIN-01、WIN-03、MIC-01。

完成标准（[功能需求文档](../spec.md) A33 A36）

- [ ] 全局键按下时，`usesTarget` 的动作带上那一刻的前台窗口（本应用自己的不算）；没有 `usesTarget` 的动作 `target` 仍为空；`Invocation.trigger` 按绑定填。
- [ ] 按组件暂停：暂停后该组件的全局键全部撤下、绑定保留，状态是新增的 `BindingState.paused`（不是 `.suspended(nil)`，也不是冲突）；`shortcut(for:)` 与 `.shortcuts` 的 `combo(for:)` 对它返回 nil，菜单与搜索不显示这个键，快捷键页显示「已暂停」；恢复后按原绑定重新注册，注册不上的照常显示「已被占用」；偏好重启后仍在。
- [ ] 「该不该注册」只在一处判断（正在录入、`pauseAll()` 的占用数、所属组件被暂停）：暂停组件 A 后开始录入再结束，A 的键仍没有注册；两份 `pauseAll()` 的凭据结束一份时全部仍撤着；录入期间调 `setPaused(false)`，录入结束后才注册。
- [ ] `recheck()`：重读系统保留键；记了失败的绑定各再试一次；已注册成功的不动、不注销（只读的查看不能让一个原本能用的键变得不能用）；一次核对里系统保留键只读一次；正在录入或全局键被暂停时不注册任何键；没有任何状态变化时不发变化通知；快捷键页出现时调用一次。
- [ ] `.shortcuts`：实现由组件编号与 Owner 两个参数构造；`combo(for:)` 与菜单显示的是同一个值；`pauseGlobalKeys()` 与录键共用一条路，可叠加，全部凭据结束才恢复；订阅 `owner.onRevoke`，组件没有结束凭据就被停用时它领的占用自动结束。
- [ ] `prefersHold` 的动作新绑定默认按住；快捷键页的界面名先读 `scopeTitles`，再退回原表与组件标题。
- [ ] 快捷键页的模型提供两个方法供 F06 的设置定位调用：滚到并标出某个动作那一行；打开某个组件的批量预检面板，冲突的列在上面并写明结果，只应用可用的。录到 ⌘N 这类常用组合时给一句提醒但不拦；已被登记成固定按键的（⌘⏎、⌘S、⌘O）仍按 CTL-03 拦下并点名是哪个界面。
- [ ] 截图现有的快捷键测试不改而通过。
- [ ] 本卡测试和宿主构建通过，记录系统版本、开关、权限、真实验证与未测范围。
