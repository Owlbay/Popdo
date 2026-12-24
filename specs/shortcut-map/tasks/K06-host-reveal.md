# K06 定位到设置里的某一行

指派：opus　　依赖：K01、K07

背景：组件想说「去修改」「去开启」「去允许」，现在做不到：它拿不到设置窗，设置窗也只能跳到页、跳不到行。这张卡加一个宿主能力（F6），并让快捷键页能被定位到某个动作那一行（规格第 6、8 节）。

范围：

- 要改
  - `Packages/Toolkit/Sources/Core/Contracts/HostServices.swift`：在末尾新增去处的枚举（快捷键页、其中某动作那一行、某功能的页、去允许**某组件的**某权限）、协议和能力钥匙 `host.reveal`。只增不改，`contractVersion` 不动。形状见规格第 9 节草案的 `RevealTarget`。
  - `App/Settings/TapSettingsWindow.swift`：`present` 能带上「定位到哪个动作」。
  - `App/ShortcutSettings/ShortcutModel.swift`、`ShortcutsPage.swift`：见要点。
  - 新建 `App/Shell/System/SettingsReveal.swift`：实现上面的协议。
  - 新建 `AppTests/RevealTests.swift`，套件名「定位到快捷键」，**不带** `.ownsScreen`，只测模型。要开窗口才测得到的两例（滚动、键盘焦点）加进 `AppTests/ShortcutTests.swift` 的套件「快捷键设置」。
- 主会话加：`App/Composition/Composition.swift` 里登记 `host.reveal` 的那一行。
- 不许碰：`StatusMenu.swift`（菜单栏图标的规则不变，界面规格决策 18）、`HotkeyCenter`、快捷键页的录入逻辑、`SystemPermissions.swift` 的行为。
- 可参照：`App/Composition/Selection+Registration.swift`（登记能力）、`App/Shell/System/SystemPermissions.swift`（`request` 已经分得清问没问过）。
- 照画板：KeysJumpSettings。

要点：

- 定位到快捷键页某一行，要一次做完五件事，少一件用户就看不到那一行：
  1. 清掉页里残留的查找词。
  2. 退出「固定按键」子页。这个状态现在是 `ShortcutsPage` 私有的，要挪到模型里才改得到。
  3. 选中这个动作。
  4. 滚到它。现在滚动写在「选中项变化」时，页面第一次出现前设的选中不会滚，要补上。
  5. 键盘焦点落在这一行上，而不是侧栏。
- 结果要**与用户自己在页里点选这一行完全相同**：用现有的选中样式（`ShortcutRowView` 里那块 16% 强调色的底），不新增样式。不要用侧栏查找命中的那种 2 点描边（`searchMark`），它也容易被看成录入框。
- 不自动进入录入。跳过去就吞掉用户下一次按键是不对的。
- 动作不在页里（功能没登记、不是可绑定的动作）时，停在页头，不报错。
- 「去某功能的页」用现有的页编号。
- 「去允许某组件的某权限」：用途从这个组件的清单里取（先看可选权限的说明，没有再看必需权限的），然后调用宿主现有的 `PermissionAccess.request`。没问过时它先出说明窗再让系统询问，问过没给时它出说明窗再打开系统设置，这张卡不另写分支。组件不直接碰权限接口。
- 设置窗已经开着、正停在别的页，也要能跳。

完成标准（「通过」的定义见 [README](README.md)）：

- [ ] `swift test --package-path Packages/Toolkit --filter ContractsTests` 通过
- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' build-for-testing` 成功
- [ ] 统一跑（主会话，用户离开时）：`xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test -only-testing:AppTests/定位到快捷键 -only-testing:AppTests/快捷键设置 -only-testing:AppTests/固定按键` 通过。套件「定位到快捷键」里新增：定位之后查找词为空、不在固定按键子页、选中的是那个动作；定位一个不存在的动作不崩、停在页头；定位不会进入录入；去允许时传给权限接口的用途是那个组件清单里的那一句。套件「快捷键设置」里新增（要开窗口）：定位后那一行滚到看得见；键盘焦点在列表上
