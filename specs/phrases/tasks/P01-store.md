# P01 短语的存取

指派：opus　　依赖：无

背景：短语是用户自己写的，只有这一份。先把读、写、坏文件的处理做对，后面的卡只管调用。

范围：

- 要改：`Packages/Toolkit/Package.swift`（目标 `PhrasesList`，目录 `Plugins/Phrases/List`，依赖 `Look`；测试目标 `PhrasesListTests`；写进 `Toolkit` 产品）。
- 新建：`Plugins/Phrases/List/{Phrase,PhraseStore}.swift`、`Tests/PhrasesListTests`。
- 不许碰：`App`、`Core`、别的插件。
- 参照：原子写入与日期格式看 `Plugins/Record/Common/ClipLibrary.swift`；磁盘满怎样认看 `Plugins/Clipboard/History/Store`。

要点：

- 照规格第 5 节。上限在这里核对，不只靠界面。
- 存盘成功才改内存里的那份；失败时文件逐字节不变。
- 坏文件与版本更新的文件，任何写入都要拒绝。「重新开始」单独一个方法：先改名留底，改名不成就不动。
- 错误里不带短语内容。

完成标准：

- [ ] `cd Packages/Toolkit && swift test --filter '^(PhrasesListTests|ContractsTests)\.'` 通过
- [ ] 各有测试：增、改、删后重新读出一致；含换行、首尾空格、表情的内容不变；坏文件、版本 2、没权限、写不进；第 501 条；60 字与 4,000 字的边界；同时存两条都在；「重新开始」留了底
