# T25 剪贴板历史

指派：sonnet　　依赖：T02、T03、T04、T06、T07、T08，且 `feat/clipboard-unlimited` 的 C06 已合入

范围：`Plugins/Clipboard/History`，合入前数过 205 处，合入后重数。

照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- `RowText.swift:9-33` 手拼「刚刚、昨天、周几、月日」，改用 `Words.locale` 的格式。中文界面要与现在一样；做不到的写进报告。
- 「7 天、500 条、不限」写整句；`picker(…, unit:)` 一类把单位当参数的拆开。
- 存进库里的标题「X 等 N 个」跟产生时的界面语言，旧的不改，不迁移。
- 开启前确认里有两处「保存」（`HistoryConsent.swift`）：一个是选项名、一个是行名，T04 之后可以写明单选并到哪一行，在这里写上，不再靠同名合并；意思是「保存多久」，用 `tr(key:)`。
- `run("打开剪贴板历史")`、`use("查找历史")` 这类占用名会在停不下来时露出，要取字。
- `HistoryEnvironment.swift:102` 按名称排应用的 `localizedStandardCompare`，改用按 `Words.locale` 比的写法；中文界面次序会变，写进报告。
- `HistoryComponent.swift:545-553` 自带的权限名称表换成引用 T06 给的写法。
- 清单里的名称与别名用 `name`、`synonyms`。

完成标准（另加总览里那五条）：

- [ ] `pkgtest.sh <目录> --filter '^(ClipboardHistoryTests|ClipboardHistoryComponentTests)\.'` 通过
- [ ] `apptest.sh <目录>` 跑「剪贴板历史装配」「截图进历史」通过；「剪贴板历史接入」要屏幕，记待补
