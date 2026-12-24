# F10 菜单与失败提示按声明生成

归属：框架　　指派：sonnet　　依赖：F01、F04、F09

照哪些画板：Menu、BaseMenuAll、BaseMenuStates、ClipMenu、ClipMenuPaused、WinMenu

另注：图标的红点与计时、带任务名的操作行属于补卡「菜单栏活动状态」，在本卡之后做。测试只对一个 `NSMenu` 调 `menuNeedsUpdate` 后读菜单项，不弹出菜单。

背景：每个插件交付时都要请主会话改 `StatusMenu.common`、`FailureNotice.titles`。改成读清单，以后不再为此动这两个文件（[框架扩展设计](../design/framework.md) E13）。

范围：`App/Shell/StatusMenu.swift`、`App/Shell/FailureNotice.swift`、`Composition.swift` 的接线（不超过五行）及相应测试。只改本卡负责的功能和登记，不改其他插件或组件的内部实现或放宽验收条件。参照[任务索引](README.md)。

需求范围：HST-02、HST-04、界面规格第 5 节。

完成标准（[功能需求文档](../spec.md) A33）

- [ ] 首层常用项按固定次序写全（搜索、区域截图、截图识字、文字翻译），不可用或没交付的不列。
- [ ] 「全部工具」里同一组件的动作超过 8 个时收进以组件标题命名的子菜单，不同 `placement.section` 之间画分隔线（不看 `placement.group`）；不超过的照旧。
- [ ] 保持项带 `detail` 时显示状态文字，`count` 为 0 不画徽章，`more` 里的动作列在其后。
- [ ] 动作写了 `isToggle` 且等于本组件一条活动的 `control` 时这一行打勾；没写 `isToggle` 的（「暂停索引」这类）即使是某条活动的 `control` 也不打勾；活动被系统暂缓时行尾写暂缓短句。
- [ ] 菜单打开时取一次前台窗口（F09 的 `ScreenTargets.frontWindow()`），`usesTarget` 的动作带上它。
- [ ] 失败提示的标题先读 `failureTitle`，再退回原表；`.failed(.told, …)` 不弹窗但功能页照记。
- [ ] 本卡测试和宿主构建通过，记录系统版本、开关、权限、真实验证与未测范围。
