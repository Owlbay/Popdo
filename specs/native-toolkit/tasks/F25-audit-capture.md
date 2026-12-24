# F25 验收补漏：截图、贴图与只有图标的按钮

归属：截图、底座　　指派：opus　　依赖：F24

背景：规格 B27 要求每个只有图标的按钮在悬停和旁白下都有名称，核对时发现六处没有悬停提示。

## 要修的

给下面各处加悬停提示，文字与旁白名相同：`App/ContentIntake/IntakeView.swift`（移除、关闭）、`Shared/Look/SearchParts.swift`（条件标签与排除项的叉）、`Plugins/Shortcuts/Map/MapView.swift`（清除这个键）、`Plugins/Windows/Layout/Settings/LayoutTab.swift`（间距加减）、`Plugins/Windows/Layout/Settings/ZoneMap.swift`（屏幕角和边的按钮）、`Shared/RequestReview/RequestReviewView.swift`（试听、停止）。再全库扫一遍，漏的一并补。

补一条检查，拦住以后再写只有图标、没有悬停提示的按钮；用扫描源码还是看辅助功能树，按误报少的来。

另修一处换主题：首次打开窗口选「自选」后，没勾选的选项文字不跟着换主题（`App/Onboarding/PurposeView.swift` 的 `CheckBox`，标题是带颜色的属性文字）。`AppTests/各主题出图` 的「首次打开」现在就因此失败；别处用同样写法的一并查。

## 只补用例

- A24：用正式组件把 剪贴板导入 → 遮挡 → 识字 → 改字 → 翻译 → 钉住 → 停用编辑、识字、翻译 → 复制贴图 走成一条。识别文字里没有被遮的内容，贴图是改过的原文加译文。
- A29：拖入多文件、损坏图、中途取消，剪贴板的计数与内容都不变。截图前已隐藏的贴图，截图后仍隐藏。`capture.shot`、`capture.editor`、`capture.pin` 的清单不含外发能力。取字框选途中前台仍是原来的应用。
- A30：正式的识字与贴图共用一张图，依次放掉，最后账本为空。

## 完成标准

- [ ] 六处与扫描出的其余按钮都有悬停提示，检查能抓住新加的漏网。
- [ ] 补的每条用例，临时改坏对应的产品代码时会失败。
