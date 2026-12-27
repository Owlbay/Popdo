# E16 搜索里换深浅色与主题

指派：sonnet　　依赖：T15

背景：搜「深色」「主题」什么也没有，只能进设置找。

范围：

- 要改：`App/Shell/HostComponent.swift`、`App/Shell/AppDelegate.swift`（`Shell` 加两个方法）、`App/Appearance/AppearanceCenter.swift`、`App/Composition/Host/*` 里接线的一处；`AppTests/{AppearanceTests,HostTests,Support}.swift`。
- 不许碰：`Core/Contracts`、设置页的外观一组。
- 画板：SearchExtraStates 的「换深浅色」。

要点：

- 四条命令照规格第 5 节末段。只进搜索，不进菜单栏、全部工具与快捷键页。
- 换外观的动画要从一个控件展开；从搜索来的没有控件，加一个不带动画的入口，别的步骤与设置里完全一样，也存偏好。
- 已经是深色的不列「深色」，其余同理。
- 叫法：深色＝夜间、暗色、dark；浅色＝日间、亮色、light；更换主题＝外观、皮肤、配色，再加上「深色」「浅色」两个名称和它们的全部叫法。
- 「外观跟随系统」不加「深色」「浅色」：已经是深色时它会排到第一，用户搜「深色」一回车，反倒可能变成浅色。
- 「更换主题…」打开通用页的外观一组。

完成标准：

- [ ] `apptest.sh <目录> -only-testing:AppTests/外观设置 -only-testing:AppTests/搜索规则 -only-testing:AppTests/固定按键` 通过
- [ ] 已经是深色时搜「深色」，只有「更换主题…」
- [ ] 四条各一条测试；换完重开应用仍是它
- [ ] 叠入后由主会话跑 `ContractsTests`（用词与颜色检查）通过
