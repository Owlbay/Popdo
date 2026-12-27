# C06 磁盘余量、开启前确认与提示

指派：opus　　依赖：C05

背景：不限容量之后要有刹车；开启前确认要能选新档位（规格第 7 节，第 8 节「开启前确认」「提示」）。照画板 ClipFirst、ClipFirstForever、ClipFirstAgain、ClipStates。

范围：

- 要改：`HistoryEnvironment.swift`（加可用空间一项）、`HistoryComponent.swift` 的 `take`、`tell`、状态与 `open()`、`Store/Quota.swift` 或入库处的拒绝原因、`Settings/HistoryConsent.swift` 的 `HistoryConsent`、`Settings/HistorySettingsSection.swift` 的状态行、`Panel/HistoryPanelModel.swift` 与 `HistoryPanelView.swift` 的警告条；两个包测试目标；`AppTests/ClipboardHistoryWiringTests.swift`、`OnboardingTests.swift` 里跟着变的断言。
- 不许碰：设置区的其余部分、面板的其余部分、公共契约、录制的代码。
- 可参照：`Record/Common/ClipWriter.swift` 取可用空间的写法（不导入它，照抄那两个键与「报 0 当读不到」）。

要点：

- 余量在后台读，实测一次约 30 毫秒，不放主线程；每次入库读一次，不缓存、不定时读。
- 余量不足和写入时磁盘已满都是新的组件状态，写法与按钮照规格第 7 节。现在采样器只在「正在记录」时跑，这两种状态下必须继续跑，否则永远等不到下一次存成功。菜单栏的那一行来自 `holdings`，现在对这类状态返回空。
- 提示的规则、去重、按钮去向照现有 `tell`。
- 确认前先查库里的策略与条数，三种情形照规格第 3 节的表：有记录、没有记录、打不开。打不开就不问、不存同意。不给菜单就是 `Question.choice` 为空，文字写进说明行。
- 三个入口（设置开关、首次打开窗、快捷键与菜单走的 `HistoryComponent.open()`）都要带上这份信息。`open()` 现在没有传数据目录，查不到已有历史；「重置设置」后开关仍开着，这条路最常走到。
- 选了菜单里的值：先确认偏好能存，再写库，最后写同意。首次打开窗勾选时会预演一遍（`Consent.swift` 的 `Sealed` 只拦偏好，拦不住写库），关窗要当没问过。

完成标准：

- [ ] 规格 U05、U03 的确认部分、U06 里记录途中与开库时磁盘已满、U08 里开启前确认的测试通过；开启前确认的三种情形、四种上限写法各有断言；开着时重置设置再从菜单打开，看到的是现有策略与条数、没有菜单，同意后库里的策略不变
- [ ] `pkgtest.sh` 跑两个包测试目标、应用测试「剪贴板历史装配」「用途选择」「截图进历史」「交付清单」通过
