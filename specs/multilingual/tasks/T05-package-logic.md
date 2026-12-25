# T05 包里拿文字当逻辑的地方

指派：opus　　依赖：无

背景：同 T04，换到包里。

范围：

- 要改

| 位置 | 现在 | 改成 |
|---|---|---|
| `Plugins/Windows/Layout/Commands/LayoutNotice.swift:6`、`Settings/LayoutSettingsView.swift:7`、`Settings/LayoutSettingsModel.swift:59` | 中文 `rawValue` | 英文代号加 `title` |
| `Core/Contracts/KeyCombo+Text.swift:20` 的 `searchNames` | 查找词取自显示与旁白的字 | 另存一份固定的中英文叫法，与显示分开 |
| `Plugins/Record/Video/VideoComponent.swift:112`、`Plugins/Record/GIF/GIFComponent.swift:138` | 错误文字是「磁盘已满」「处理不过来」「录制出错」之一才说原因 | 按原因的种类判断，文字只用来显示 |
| `Services/KeyDirectory/Keystroke.swift:30、41、55` | 解析「地球仪」「方向键」「…键」 | 保持原样，行尾注明「不译：用户输入」 |

路径都在 `Packages/Toolkit/Sources/` 下。

录制那一行多说几句：这三句由别处产生，`Record/Common/ClipWriter.swift:307-311`（已有 `ClipWriter.Failure` 三种）和 `Services/LiveCapture/ActiveLive.swift:198`，经 `ActionError.failed` 传到组件，后两句的代号又都是 `.capture`，分不开。以后它们分属 T09、T14 两份表，译法一不同，提示就退回「开始后马上就停止了」。要改的文件连同这两处与 `Take.swift`、`GIFTake.swift`。种类怎样带到组件由实现者定，但不改 `ActionError` 现有的 case。「系统声音中断」「麦克风断开」现在不算说得出原因，照旧。

- 不许碰：`FoldersModel.swift:102` 的「这个目录」（归 T26）、`ExternalTranscription.swift:64` 按「，」切错误文字（归 T23）、`ProviderDirectory.swift:13`（归 T23）、`KeySnapshot.swift:217`（归 T19）。它们所在的文件或依赖正被分支改。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(ContractsTests|KeyDirectoryTests|WindowsLayoutTests|ShortcutsMapTests|LiveCaptureTests|RecordCommonTests|RecordVideoTests|RecordGIFTests)\.'` 通过，要屏幕的记待补；`HotkeyCenterTests` 由主会话补跑（见总览「每张卡都要满足」）
- [ ] 新用例：把「回车」的旁白叫法换掉后，查「回车」「回车键」「return」「↩」仍找得到
- [ ] 新用例：把录制的三句原因换成别的字，提示里仍说得出对应的原因；系统声音中断时仍是「开始后马上就停止了。」。视频、动图各一套
- [ ] 存过的窗口布局设置照常读出（代号变了，但确认过它们没有存盘；存了的要能读旧值）
- [ ] 界面文字逐字相同
