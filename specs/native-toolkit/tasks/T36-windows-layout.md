# T36 窗口目标与分区快捷键

归属：窗口 windows / 窗口布局 windows.layout　　指派：opus　　依赖：T03、T04

照哪些画板：WinMenu、WinSearch、WinSetLayout、WinSetDefault、WinSetPreset、WinSetApps、WinSetNoPerm、WinLimit、WinDialogs、WinStates

另注：默认值以 WinSetDefault 为准；21 个分区图自绘；WinPanel、WinPanelStates 归新卡「窗口布局面板」

背景：定位原窗口，按权限和排除名单执行单窗布局、间距、大小、比例循环和还原。

范围：Plugins/Windows/Layouts、Plugins/Windows/Commands 与宿主窗口命令登记及对应测试。不改其他插件或组件的内部实现及系统设置。参照[任务索引](README.md)与[窗口专项](../../../docs/research/11-window-management.md)。

需求范围：CTL-01、CTL-04、WIN-01 至 WIN-08。以本卡职责为界。

完成标准（[功能需求文档](../spec.md) A25 A33 A36）

- [ ] 菜单、搜索和热键命中同一目标。冲突不覆盖旧键。覆盖窗口切换、权限撤销和最小尺寸约束。
- [ ] 验证 1440 点示例和连续调整仅还原上一步，关闭插件不改变现有位置。
- [ ] 本卡测试与宿主构建通过，记录实际环境与验证缺口。
- [ ] 应用只接受移动时记录原矩形并提示，完整失败不覆盖还原点，部分还原后可重试。
- [ ] 窗口布局只声明动作，由 T04 绑定。清除按键不影响其他入口，改名不丢原配置。
