# U22 外观设置与「通用」页

归属：底座　　指派：opus　　依赖：U21、F06

背景：让用户能选外观和主题，选完整个应用都换，重启后还在。这张卡先直接换，不带动效，动效归 U23。「通用」页原来要等 T08，这两行不依赖它，所以提前建这一页。

## 范围

要改的文件：
- 新建 `App/Appearance/AppearanceCenter.swift`（读写偏好、设外观与主题、让所有窗口刷新）。
- 新建 `App/Settings/General/GeneralPage.swift`、`App/Settings/General/AppearanceRows.swift`。
- 新建 `App/Composition/Host/Appearance+Registration.swift`；`App/Composition/Plugins.swift` 的登记清单加一个名字；`App/Composition/Composition.swift` 不超过三行接线。后两个文件由主会话合入。
- 新建 `AppTests/AppearanceTests.swift`；`AppTests/HostTests.swift`、`AppTests/RegistrationTests.swift` 见下。
- 文档不归本卡：规格第 10 节列的几处由主会话在 U21 开工前改好。

不许碰：`App/Settings/` 里已有的文件（F06 刚改完，`TapSettingsWindow.swift` 归 U23）；`Look/`；`Packages/` 的其他源码。

可参照：登记一页的写法 `App/Composition/Registration.swift` 的 `pages`、`launch`；偏好读写 `Composition.init` 里的 `host.hotkeys`；AppKit 控件放进 SwiftUI、不依赖系统「键盘导航」的写法 `App/Settings/SidebarView.swift` 的 `FilterButton` 与 `App/Settings/Features/FeatureParts.swift` 的 `HeaderSwitch`；补画焦点框 `Look/KeyFocus.swift` 的 `FocusRing`；一整组接方向键 `App/ShortcutSettings/ShortcutsPage.swift` 的列表；偏好存进临时目录、不带 `.ownsScreen` 的测试 `AppTests/ExternalTests.swift`。

## 照哪些画板

BaseGeneral 的页头、卡片、行距。外观这张卡片画板没有，以规格第 6 节为准。

## 要点

- 见规格第 1、4、6 节。文字只有规格里那几个，不加说明。
- 换的四步次序照规格第 4 节；前两步要关掉 SwiftUI 和图层的动画，否则颜色会慢慢过渡，U23 的圆里就还是旧色。
- 启动时在 `launch` 里应用，早于任何窗口出现。
- 从没上过屏的窗口不会自动跟着换：把它自己的外观设成与应用相同再清空即可（实测）。只对没显示、自己也没设过外观的窗口做；正显示着的、自己设了外观的和菜单栏图标不碰。
- 第 3 步叫 `Look` 的「跟上当前样子」，不在这里另写一份。
- 外观管理还要听三样：系统换深浅、「增强对比度」、「降低透明度」，各做什么见规格第 4 节的小表。
- 选的和现在看起来一样时，四步照做，不能只存偏好：否则系统是深色时从「跟随系统」改「深色」，天亮后会自己变回浅色。
- 窗口清单、「设应用外观」、辅助功能开关、偏好都从外面传入，默认取真的。
- 外观的分段控件用 AppKit 的 `NSSegmentedControl`，三段等宽。SwiftUI 的分段给不出每段的位置，U23 要用它算起点。用子类：`acceptsFirstResponder`、`canBecomeKeyView` 自己答，左右键自己换选并发出动作，有焦点时用 `FocusRing` 画框；其余按键交还系统。系统自带的这时停不了 Tab、不理左右键（实测）。
- 主题小样是一组：整组停一次 Tab，左右键换选，不给每张小样各设一站。
- 小样要的全部主题与颜色从 `@_spi(Appearance) import Look` 取。
- 选择的入口带上「从哪个控件的哪一点来」，本卡先不用，U23 接上，不必再改页面。
- 页面编号 `general`，`Composition.generalPages` 里已有位置。

## 要改的现有测试

- `AppTests/HostTests.swift`「设置窗口首次显示就有标题_…」（`:131` 起）：首次打开的标题改成「通用」，页面编号最前面加 `general`。
- `AppTests/RegistrationTests.swift`「登记的页面与搜索来源接在固定的后面」（`:69` 起）：两处页面编号最前面都加 `general`。
- F06 会先把编号 `shortcuts` 改成 `hotkeys`，以合入后的为准。

新增套件「外观设置」「通用页」，**不带 `.ownsScreen`**：带了就只能等用户离开电脑才跑。因此不调用 `present()`；窗口用上不了屏的替身；只处理传进去的窗口；要改真的 `NSApp.appearance` 或当前主题的一段，从改到还原之间不挂起。

## 完成标准

- [ ] 不要屏幕：`swift test` 全部通过；`xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test -only-testing:AppTests/外观设置 -only-testing:AppTests/通用页 -only-testing:AppTests/登记骨架` 通过，即规格 C05、C06。期间没有窗口上屏，没有改系统外观和真实偏好。
- [ ] 要屏幕，由主会话在用户离开电脑后跑：应用测试全量通过。builder 不跑，在报告里写「待主会话跑」。
