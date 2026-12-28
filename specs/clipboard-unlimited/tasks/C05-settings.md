# C05 设置区：档位、按类型、占用空间、清理面板

指派：opus　　依赖：C04

背景：用户看得见的主要部分（规格第 8 节）。照画板 ClipSettings、ClipSettingsUnlimited、ClipSettingsByKind、ClipSettingsOff、ClipCleanup、ClipCleanupStates、ClipDialogs，数值在 `docs/design/f_clip.py`。

范围：

- 要改：`Settings/HistorySettingsSection.swift`、`Settings/HistoryConsent.swift` 里的 `HistoryQuestions`、`Panel/RowText.swift`；新建 `Settings/CleanupSheet.swift`；`SettingsTests.swift`、`LayoutTests.swift`、`ThemeTests.swift`、`RowTextTests.swift`；`AppTests/ClipboardHistoryWiringTests.swift` 里跟着变的断言。
- 不许碰：存储、`Look`、别的功能页。
- 可参照：`Search/Index/Settings/AddFolderSheet.swift`（设置里弹出的面板；**它的主按钮是回车，这里不能照抄**，删除配 ⌘⌫）；`FoldersSection.swift` 的比例条。

要点：

- 档位、数字、条数的写法收在一处，确认框、提示、开启前确认都用它，C06 直接调用。
- 「按类型」点开时不改任何值，也不弹询问。
- 改紧时的询问标题按改的那一项写；从「按类型」换回一个统一档位也可能删东西，同样先问。
- 清理面板里换条件时，旧的预览结果迟到不能盖住新的；预览没回来之前删除按钮不可点。
- 提示里的「清理历史…」跳来时，停在「占用空间」第一行并标出来；磁盘已满、读不出来时停在状态行；关着时停在「历史」那一行。
- 进度、停止、没有清理完、改紧之后的删除，四种状态各照画板 ClipCleanupStates，设置区重新出现时接上进行中的那一份。
- 颜色只用现有主题名；只有图标的按钮要有悬停名（两项都有测试拦着）。

完成标准：

- [ ] 规格 U08 中设置区那一半的测试通过；离屏出图浅色深色各一遍，与画板逐处核对，写进报告
- [ ] `pkgtest.sh <目录> --filter '^ClipboardHistoryComponentTests\.'`、`ContractsTests` 的「界面颜色」「图标按钮的名称」「界面用词」、应用测试「剪贴板历史装配」通过
