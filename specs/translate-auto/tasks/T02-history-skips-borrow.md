# T02 剪贴板历史跳过取词借用的那一段
指派：opus　　依赖：T01

背景：模拟 ⌘C 那一下，选中的文字会短暂出现在通用剪贴板，随后被还原。历史不能把这两次变化记下来。规格第 6 节。

范围：
- 改：`Packages/Toolkit/Sources/Plugins/Clipboard/History/Recorder/Sampler.swift`、`HistoryEnvironment.swift`、`HistoryComponent.swift`（清单 `optional` 加 `clipboardBorrow`）；`Packages/Toolkit/Tests/ClipboardHistoryTests/`。
- 不许碰：`Screening.swift` 的筛选规则；存储；面板。
- 参照：`Sampler.pauseWhileWriting`（停住、写完把基线设到新计数）。
- 没领到 `clipboardBorrow` 时行为与现在完全一样。

完成标准：
- [ ] `make test T=ClipboardHistoryTests` 通过，含：借用期间不采样；`restored` 有值时基线跟到它、这一段不产生条目；`restored` 为 nil 时不动基线、之后的复制照常记录
- [ ] `make test T=ClipboardHistoryComponentTests` 通过
- [ ] `make check` 通过
