# T10 契约与运行时

指派：sonnet　　依赖：T02、T03、T04、T05、T06、T07、T08（`Manifest.swift`、`KeyCombo+Text.swift` 前几张都改过）

范围：`Core/Contracts`（除 `CommandSearch.swift`、`SearchSource.swift`、`FileWork.swift`，后两个跟搜索分支走，归 T26）、`Core/ActivityLedger`、`Core/PluginRuntime`、`Core/WorkBudget`，共 69 处。

照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- `KeyCombo+Text.swift` 的旁白键名要译（Return、Left Arrow…）；T05 分出来的查找词不动。修饰键已经念英文，不变。
- 「仍占用：…」（`PluginRuntime.swift:329` 附近）改成整句加列表，占用名由各模块取好字再传来。
- 退让原因（`DeferralText.swift`）、任务状态是跨模块共用的，译名以用词表为准。
- 从 `unmoved.txt` 删 `Core/Contracts` 那一行时，把 `Core/Contracts/FileWork.swift` 单列进去：它归 T26，来自 `feat/search-navigation`。

完成标准（另加总览里那五条）：

- [ ] `pkgtest.sh <目录> --filter '^(ContractsTests|ActivityLedgerTests|PluginRuntimeTests|WorkBudgetTests)\.'` 通过
