# 改名任务

规格：[../spec.md](../spec.md)。T01、T03 已合入 `main`，T02 已写好并用假数据测过；T04 等用户说要换新版时再做。

其他分支合并后怎么接上：从最新的集成分支切出新分支，把 `specs/rename-popdo/` 带过去，运行 `python3 specs/rename-popdo/rename.py`，照 T01、T03 的完成标准再检查一遍。

| 卡 | 标题 | 指派 | 依赖 |
|---|---|---|---|
| [T01](T01-code-identity.md) | 工程、代码与标识改名 | opus | 无 |
| [T02](T02-migrate-script.md) | 搬数据的脚本与测试 | opus | 规格定稿 |
| [T03](T03-docs-design.md) | 文档与设计稿改名 | sonnet | T01 |
| [T04](T04-switch-over.md) | 换新版、搬数据、验收 | opus | T01、T02、T03 |

T01 与 T02 不碰同一批文件。每张卡审查通过后单独提交，T04 不产生代码提交。
