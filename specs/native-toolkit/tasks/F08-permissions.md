# F08 按需权限

归属：框架　　指派：sonnet　　依赖：F01、F03、T11

照哪些画板：MicSettingsPerm、WinDialogs 的权限说明、BaseSettingsData 的权限组

另注：`PermissionAccess` 仍不发给组件；动作级的 `permissions` 照旧由路由在 `perform` 前请求。本卡的测试用 `FakePermissions`，不触发任何系统授权窗。

背景：听写的语音识别权限只有选系统识别时才要，辅助功能只有开了插入才要，麦克风要在 `perform` 里问才能处理「授权期间松手」；窗口布局要知道授权变了（[框架扩展设计](../design/framework.md) E6 的 `.permissions`）。T11 已把系统请求改成异步并补了麦克风分支。

范围：`App/Shell/System/SystemPermissions.swift`（语音识别分支）、`App/Shell/System/PermissionGateway.swift`（新）、`App/Composition/Host/Permissions+Registration.swift` 及相应测试。只改本卡负责的功能和登记，不改其他插件或组件的内部实现或放宽验收条件。参照[任务索引](README.md)。

需求范围：8.2、MIC-01、MIC-02、WIN-02。

完成标准（[功能需求文档](../spec.md) A36）

- [ ] `.permissions` 按 Owner 发放；实现由组件编号与 Owner 两个参数构造（设置区用的那一份组件是被设置的组件、Owner 是宿主租约），只放行该组件清单 `permissions` 里写了用途的权限，其余抛 `.notAccepted`；`request` 用清单里的用途说明走与路由同一套说明窗；已经问过没给的不再弹系统窗。
- [ ] `request` 的取消：用一个永不答复的假系统请求，Task 取消后立即抛 `.cancelled`；Owner 作废后立即抛 `.cancelled`，组件停用不被拖住；之后迟到的答复被丢弃，不再触发任何回调。
- [ ] `request` 返回假之后调用方按约定抛 `.failed(.told, …)` 或 `.cancelled`：有一条走路由的测试，断言这种情况下宿主的说明窗只出现过一次。
- [ ] `changes` 在请求结束、本应用回到前台时发出；辅助功能授权变化的系统通知**待实测**，收得到就接上，收不到在报告里写明。
- [ ] 语音识别：查询以系统状态为准，受限按没给；第一次请求走系统弹窗，问过之后改为打开系统设置对应面板。
- [ ] 给 F06 一个入口：对某个权限「先出说明窗再请求」与「打开系统设置对应面板」。`RevealTarget.permission` 的跳转本身在 F06。
- [ ] 本卡测试和宿主构建通过，记录系统版本、开关、权限、真实验证与未测范围。
