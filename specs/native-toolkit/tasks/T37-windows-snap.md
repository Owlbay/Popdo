# T37 拖动吸附与热区预览

归属：窗口 windows / 窗口布局 windows.layout　　指派：opus　　依赖：T36

照哪些画板：WinSnap、WinZones、WinSetSnap、WinSetSnapPick、WinStates、WinDialogs

另注：默认「关闭」；落点框用品牌黄

背景：拖动跟踪、边缘与四角优先级、吸附开关、修饰键模式及取消。

范围：Plugins/Windows/Snapping 与预览，复用 T36 窗口动作及对应测试。不改其他插件或组件的内部实现及系统设置。参照[任务索引](README.md)与[窗口专项](../../../docs/research/11-window-management.md)。

需求范围：CTL-04、WIN-09 至 WIN-11、WIN-14。以本卡职责为界。

完成标准（[功能需求文档](../spec.md) A26 A36）

- [ ] 松手前不提交窗口布局，切区、移出、Esc、关闭及撤权均清除预览。
- [ ] 验证拖动文件或贴图不误触、截图和录屏时不吸附，吸附关时热键可独立使用。
- [ ] 本卡测试与宿主构建通过，记录实际环境与验证缺口。
- [ ] 确认松手后由 T02 分发同一布局动作，目标变化不改动新窗口，指针移动过程只由本插件计算预览。
