# T38 多屏移动与窗口联测

归属：窗口 windows / 窗口布局 windows.layout　　指派：opus　　依赖：T36、T37

照哪些画板：WinScreens、WinSeam、WinDialogs、WinLimit、WinStates

另注：竖屏叫上 / 中 / 下；面板在竖屏上的样子（WinPanelStates「窗口在竖屏上」）归新卡「窗口布局面板」

背景：处理不同方向、缩放、相邻接缝与显示器断开，验证插件资源回收。

范围：Plugins/Windows/Displays、Tests/Integration/Windows 及多屏协调及对应测试。不改其他插件或组件的内部实现及系统设置。参照[任务索引](README.md)与[窗口专项](../../../docs/research/11-window-management.md)。

需求范围：WIN-01 至 WIN-14，重点 WIN-11 至 WIN-14。以本卡职责为界。

完成标准（[功能需求文档](../spec.md) A25–A27 A33）

- [ ] 单屏跨屏动作禁用。双屏测试共享边停留、循环移动、边距换算、断屏还原和可见标题栏。
- [ ] 复测排除应用、权限变化及热键冲突；启停十轮后无监听残留，不改系统或 Rectangle 配置。
- [ ] 本卡测试与宿主构建通过，记录实际环境与验证缺口。
- [ ] 对照多屏下部分成功、还原失败与断屏恢复三种情形，保证可触达标题栏和有效还原记录。
