# T07 自动检查、首次窗口、菜单与搜索

指派：opus　　依赖：T05、T06

背景：让升级自己发生，又不打扰人。

范围：`App/Updates/`、`App/Shell/{Maintenance,StatusMenu,HostComponent}.swift`、`App/Settings/FirstRun/`、`App/Composition/`、对应测试与翻译表。

做什么：规格第 2、3 节。偏好存 `host.updates`。首次窗口那一行点「开始」才写偏好；没见过它的老用户默认关。恢复模式下不自动查，但手动能查能装。

完成标准：
- [ ] 覆盖验收 A4 的触发部分与 A7
- [ ] 有新版本时菜单多一行，装完或变回最新后消失；图标状态不变
- [ ] 没有新增定时器
