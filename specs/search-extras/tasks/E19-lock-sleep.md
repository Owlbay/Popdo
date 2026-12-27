# E19 可选：锁屏与睡眠

指派：opus　　依赖：E16；用户选了才做

背景：要不要做由用户定，**建议不做**：系统已有 ⌃⌘Q 与苹果菜单，也没有找到公开的锁屏接口。

范围：

- 要改：`App/Shell/HostComponent.swift`、`App/Shell/AppDelegate.swift`；对应 `AppTests`。
- 不许碰：`Core/Contracts`。不用私有接口，不为它多要授权。

要点：

- 开工前先在真机上核对：睡眠有没有公开接口能用；锁屏除了替用户按键，有没有别的公开办法。结论先报给用户，锁屏没有办法就只做睡眠。
- 只进搜索。睡眠要再确认一次：正在录屏、听写或复制文件时写明会中断什么。

完成标准：

- [ ] `apptest.sh <目录> -only-testing:AppTests/搜索规则 -only-testing:AppTests/固定按键` 通过
- [ ] 真正睡眠、锁屏用替身测，不动用户的电脑
