# T33 通审查出的代码问题

指派：opus　　依赖：T30。先于 T29 做完

背景：译文通审（T30）时发现，有些英文不通或不准不是词的问题，要改 Swift：一个中文键用在两种场合、半句拼句、最窄时放不下。条目来自审阅者读代码的结论，**先逐条核对，不成立的写明理由、不改**。

范围：下面点名的文件与它们的翻译表、测试；`Verification/Languages` 的出图清单。译名照 `glossary.md`，不改用户定过的功能、组件、动作名。

共同要求：

- 中文界面一个字不变、一个像素不变；例外只有标了「中文也改」的几条，逐处列明。
- 另起键名时用 `tr(key:)` 写明中文原值与注释；带插值的句子不能另起键名，改成整句或别的键。
- 每处改动有用例；看得见的改完画中英两套图，最窄的窗口也画。

## 甲：应用、搜索、快捷键、窗口布局

1. `App/Shell/StatusMenu.swift`、`StatusIcon.swift`、`FailureNotice.swift`：进行中的事直接用动作名，英文成了 “Record Screen” Is in Progress、Finish “Video” first。改用活动自己的名词（Screen Recording、GIF Recording、Scrolling Capture 等，已有译名）。契约只增不改。
2. `App/Settings/…/RunningPage.swift` 的 `spokenButton`：Try Again “Clipboard History” 不成句，要 Try Again for “%@” 这样的整句。
3. `ShortcutsPage.swift` 批量改键的新值一栏「清除」用了按钮的 Clear，另起键名写 None。
4. `App/ProviderSettings/ServicesPage.swift`：最窄时名字截断后还露出一丝网址，要么整段放得下，要么不画。
5. `Plugins/Search/Index/Settings/FoldersSection.swift`：最窄时英文状态和数量被截，放第二行或允许换行。
6. `Plugins/Search/Files/…/FilesSettings.swift`：几个名称用逗号拼，改用 `Words.list`；中文结果不变，变了就只在英文里改。
7. `App/Shell/Search/SearchModel.swift` 旁白里句号后又跟逗号；`App/ContentIntake/IntakeDrop.swift` 读不了时写成 Can’t read “File”：英文另说成 Can’t read the file（中文不变）。
8. `Plugins/Shortcuts/Map`：列表行与完全读不了时的样子。键帽、文字裁掉半个的改成整个不画或换行；完全读不了时若没有「再试一次」就补上（中文也改，照用已有的词）。
9. `Plugins/Windows/Layout`：格子里放不下的键帽不露半个。

## 乙：截图、录制、剪贴板、识字、翻译、服务

1. `VideoComponent.swift`、`GIFComponent.swift`、`ScrollComponent.swift`：失败标题就是动作名（Record Screen）。另起键名写 Couldn’t Record Screen、Couldn’t Record GIF、Couldn’t Capture，中文不变。
2. `VideoComponent.swift` 的 `recover`：能恢复与不能恢复的都有时，「删除」会全删，正文却只说「另有 N 个无法恢复，已可删除」。**改成这时只删不能恢复的**，能恢复的留着，下次再问；只有一种时照旧。要有用例：删后能恢复的文件还在。中文文案不变。
3. `EditorWindow.swift` 关窗询问「不保存就会丢失。」：英文的 it 指成了图片，另起键名写 Your changes will be lost if you don’t save them.
4. `ScrollComponent.swift` 的「录制出错。」：长截图里英文写 Screen capture failed.，另起键名。
5. `PinComponent.swift` 的 `needsPermission`：没说去哪里允许，改用截图那边带设置路径的那句（中文也改）。
6. `PanelModel.swift`、`APIEngine.swift`、`ModelEngine.swift`、`SystemEngine.swift` 的占用名「翻译」：英文用名词 Translation，另起键名。
7. 剪贴板 `HistorySettingsSection.swift`、`CleanupSheet.swift`：分组标题写 History Limits、清理面板的「不限」写 Any，都另起键名；删除按钮与总数按整句给数字，写 Delete %lld Items、1,203 items (1 starred)；接「再试一次」的句子大小写一致。
8. `ExternalError.swift`：有道那一格叫 App Secret，报错也要这么叫，不说 API key。
9. `ReviewWindow.swift` 的窗口标题英文用「 — 」连接，中文不变。
10. `RegionCard.swift`：带 Review Text 时语言与服务名被截，分不出简繁。先让按钮收成图标，或换行。
11. 小事：`PanelModel.swift` 三处 Couldn’t Copy 当原因用；`VideoResult.swift`、`GIFResult.swift` 存不到时一件事说两遍；`ScrollRun` 像素数不加千分位（规格第 5 节，保持原样）；LibreTranslate 的「去申请」其实是安装说明，英文另起键名写 Installation Guide；`OCR/Vision/Wording.swift` 没用到的 `engineOnce` 删掉。

不做：`ReviewStrip.swift` 的 `.changed` 补下一步（中文也没有，等用户定）；菜单栏常用命令的 Pin 改叫 Favorites（等用户定）。

完成标准：

- [ ] 点名的每条有结论：改了，或不成立与理由
- [ ] `ContractsTests` 与改到的目标通过；中文图与留底相同，例外逐处列明
- [ ] 英文图没有新的截断，最窄的看过
