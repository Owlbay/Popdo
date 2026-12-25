# T03 新增「控制输入」权限

指派：opus　　依赖：T02 选了甲。选了乙，这张卡不做

背景：系统把「改写与投递事件」当成单独一项授权，我们的权限模型里没有。硬套成「辅助功能」会让用户无路可走：闸门看到辅助功能已给就直接返回，不弹窗也不跳转。

范围：

- 要改
  - `Packages/Toolkit/Sources/Core/Contracts/Manifest.swift`：`Permission` 末尾加 `controlInput`。
  - `App/Shell/System/SystemPermissions.swift`：查询、答复过没有、申请、去系统设置四处；`App/Shell/FailureNotice.swift`、`App/Settings/PermissionsData/PermissionsDataModel.swift`、`Packages/Toolkit/Sources/Plugins/Clipboard/History/HistoryComponent.swift` 里按权限取名称、图标的几处。编译器会指出漏掉的 `switch`，但**有两处它不会说**：
    - `PermissionsDataModel.readPermissions()` 里写死的数组 `[.screenCapture, .accessibility, …]`：漏了就没有「控制输入」这一行。加在 `.accessibility` 后面。
    - `SystemPermissions.request` 里 `if !(opensSettings && permission == .accessibility)` 这处单独的比较：问过没给时，辅助功能不再向系统请求，直接去系统设置。新权限要不要也跳过，看 `trial.md` 1.3：再次请求时系统还会弹窗就一起跳过，否则会叠两个窗。
  - `AppTests/PermissionGatewayTests.swift`、`AppTests/PermissionsDataTests.swift`、`Packages/Toolkit/Tests/ContractsTests/ComponentTests.swift`。
- 不许碰：其他权限的行为；`.accessibility` 的判断（窗口布局、听写插入都在用）。
- 可参照：名称与图标照 `speechRecognition`；请求与「问过没有」照 `screenCapture`，`speechRecognition` 的「问过没有」由系统回答，不一样。

要点：

- 界面名「控制输入」，系统里的名称与去处照 `trial.md` 1.3。
- 查询用 `CGPreflightPostEventAccess()`，申请用 `CGRequestPostEventAccess()`。系统说不出「问过没有」，按现有的自己记。
- 授权变化照现有办法重查：请求结束、应用回到前台、系统通知到达时。不新增定时器。
- 没有任何组件用它时，权限页不显示这一行。

完成标准：

- [ ] `apptest.sh <目录> -only-testing:AppTests/按需权限` 通过。新用例：没问过显示「用到时询问」；问过没给显示「去允许」，点了打开的地址是 `trial.md` 记的那一页，而且没有同时弹出系统的请求窗；给了之后不再请求；权限页有「控制输入」这一行
- [ ] `pkgtest.sh <目录> --filter '^(ContractsTests|ClipboardHistoryTests|ClipboardHistoryComponentTests)\.'` 通过
- [ ] 要屏幕：`apptest.sh <目录> -only-testing:AppTests/权限与数据` 通过，或退出码 75 并写明待补
- [ ] 测试全程用替身，没有真的向系统请求过
