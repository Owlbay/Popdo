# T08 首次配置与常用动作

归属：底座　　指派：opus　　依赖：T03、T04、U23

照哪些画板：BaseFirstCustom、BaseFirstSearch、BaseFirstShot、BaseGeneral、BaseGeneralAdd、BaseGeneralBlocked；搜索里的 BaseDropStates「功能未开启」、BaseSearchActions 的「固定」；常用项所在的 Menu、BaseMenuAll

另注：在 U20 的窗口上加用途四格；接手菜单常用项定制；确认历史用 ClipFirst 的文案；「通用」页已由 U22 建好（`App/Settings/General/GeneralPage.swift`，最上面是外观与主题），本卡在它下面加两组，不另建页

背景：首次按用途选择，之后所有开关归设置管理，避免配置被覆盖。

范围：App/Onboarding、App/FavoriteCommands、Services/LoginItem及相应测试。只改本卡负责的功能和登记，不改其他插件或组件的内部实现或放宽验收条件。参照[任务索引](README.md)。

需求范围：QCK-01 至 QCK-04、HST-01 至 HST-03、KEY-01 至 KEY-03。

完成标准（[功能需求文档](../spec.md) A02 A19 A28）

- [ ] 四种首启选择均可用键盘完成。跳过热键不抢按键，升级不强制恢复默认值。登录启动默认为关，成功、拒绝与关闭时能核对系统状态。
- [ ] 固定、移除、排序和第五项上限有明确反馈，停止录制与设置始终可达。失效动作不再执行，重新开启时遵守原排序和容量。
- [ ] 使用中文常见叫法定位命令或进入对应功能页，关闭命令不会导致查询文本外发。
- [ ] 本卡测试和宿主构建通过，记录系统版本、开关、权限、真实验证与未测范围。
