# T06 格式、排序与系统语言

指派：opus　　依赖：T01、T04（`StorageSection.swift`、`RunningPage.swift`、`PluginCenterDialogs.swift` 两张卡都改）

背景：`Locale.current` 的语言可能与界面不同：系统为日文、应用带了英文时它是 `en_JP`，中文界面里冒出过英文日期；应用内选语言还会改掉 `Locale.preferredLanguages`。规格第 5 节。

范围：

- 要改（没人占的）
  - 裸 `.formatted()`：`App/ActivityInspector/StorageSection.swift:14`、`RunningPage.swift:90`、`App/PluginCenter/PluginCenterDialogs.swift:48`、`App/Shell/StatusMenu.swift:174`、`Plugins/Record/Video/UnfinishedRow.swift:26`、`VideoResult.swift:37`、`Plugins/Record/GIF/GIFResult.swift:133、193`、`Plugins/OCR/Vision/Wording.swift:26`。
  - 写死中文地区：`App/ContentIntake/IntakeProbe.swift:37`、`Plugins/Speech/Dictation/Settings/SettingsModel.swift:64`、`Plugins/Translate/Common/Languages.swift:22`。
  - 排序：`Plugins/Speech/Dictation/Settings/SettingsModel.swift:72` 的 `localizedStandardCompare` 改用按 `Words.locale` 比的写法。
  - 权限名：新建 `Core/Contracts/Permission+Name.swift` 与 `Core/Contracts/Localizable.xcstrings`，给出三样：系统设置里的全名（录屏与系统录音、辅助功能、麦克风、语音识别）和「系统设置 › 隐私与安全性」这条路径，用 `systemName`；界面里的短名，只有「录屏」不同于全名，它是我们自己的叫法，用 `tr`。这里只提供，不改各处的调用。英文若与 T03 过目后的表不同，以表为准。
  - 系统首选语言：`Plugins/Translate/Common/Languages.swift:19`、`Plugins/Translate/System/SystemEngine.swift:11`、`Plugins/Speech/Dictation/Environment.swift:31`。
  - 语言名：发给模型的那一份固定中文，与显示用的分成两个函数（`ModelEngine.swift:107` 只换调用）。
- 不许碰（跟着各自的卡改）：剪贴板 `RowText.swift`、`HistoryEnvironment.swift:102` 的排序（T25），`FileRows.swift`、`FoldersSection.swift`、`FoldersModel.swift`、`FilesComponent.swift`（T26），`RequestSummary.swift`、各翻译厂商、`ProviderFormModel.swift`、`TranscriptionAdapters.swift`、`PanelCopy.swift`（T23、T24）。
- 不许碰：App 与剪贴板里现有的权限名称表（`FailureNotice.swift:112-123`、`PermissionsDataModel.swift:42-46`、`HistoryComponent.swift:545-553`）：`mouse-scroll` T03 会改它们，由 T22、T25 换成引用。新属性不叫 `title`，免得与它们重名。
- 不改：文件名里的 `en_US_POSIX`；`DeepLVendor.swift:8` 按地区选英式美式；识字的语言表。

要点：

- 大小、日期、列表、时长、排序各给一个共用的写法，放 `Words`，测试里能指定语言与地区。排序用 `compare(_:options:range:locale:)`，忽略大小写与全半角、认数字（试验 `i18n-fix/a.swift`）。
- `Permission` 的 `switch` 不写 `default`：`mouse-scroll` 以后加「控制输入」时由编译器提醒。
- 动手前开工一次 `git fetch`，确认上面的文件没被新提交占用。
- 决策 14：「辅助功能」「隐私与安全性」在 macOS 27 起写「无障碍」「隐私与安全」，用 `#available(macOS 27, *)` 判断，只在这一处。版本作参数传进可测的内部写法，新旧两种各有用例；英文两种相同。应用里打字查找时，新旧两个名字都要能找到，所以另给一份「两个名字都有」的查找词。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(ContractsTests|WordsTests|TranslateCommonTests|TranslateSystemTests|TranslateModelTests|SpeechDictationTests|OCRVisionTests|RecordVideoTests|RecordGIFTests)\.'` 通过
- [ ] 新用例：界面中文、地区日本时日期与大小是中文写法，0 字节不出现 `Zero`；界面英文时语言名是英文，而发给模型的指令一字不变
- [ ] 新用例：界面设为英文、系统首选日文时，「译成」与听写默认仍是日文
- [ ] 新用例：界面中文、地区日本时，语言名按拼音排；`文件2` 在 `文件10` 前
- [ ] 新用例：系统英文、界面中文时权限全名是英文，系统日文时是中文
- [ ] 报告列出中文界面里变了样子或次序的每一处，前后各一例
