# 任务卡总览

先读[规格](../spec.md)。状态不是「已定稿」就不开工。

| 卡 | 做什么 | 依赖 | 指派 |
|---|---|---|---|
| T01 | [找到网盘，列进选目录卡](T01-places.md) | 无 | opus |
| T02 | [设置里的「添加目录」改成菜单](T02-add-menu.md) | T01 | sonnet |
| T03 | [两组各自恢复默认](T03-restore.md) | T02 | opus |
| T04 | [条款、设计稿与真机清单](T04-docs.md) | T03 | sonnet |

依次做：T01 与 T02 共用新加的那一份规则，T02 与 T03 改同一个 `FoldersModel.swift`。

`feat/context-menu` 也改了 `FileQuery.swift`、`FileSource.swift`、`FilesComponent.swift` 和真机清单，还没合。谁后合谁处理冲突，合并后重跑两边的测试。
