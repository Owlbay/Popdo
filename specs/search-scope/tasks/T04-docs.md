# T04 条款、设计稿与真机清单

指派：sonnet　　依赖：T03

背景：让长期文档与画板跟上，写下只有真机能确认的两项。

范围：

- 要改：`specs/search-extras/spec.md` 第 1、6 节；`specs/native-toolkit/spec.md` 的 HST-05；`specs/native-toolkit/design/search.md`（设置区的表、选目录卡与「没查」的文字）；`docs/design/f_base.py`（`diradd`、`set_search`、`dirstates`）、`f_search.py`（选目录卡、没有结果）及重新生成的 `boards.md`；`docs/status/device-tests.md` 与 `docs/README.md` 的项数。
- 不许碰：代码、测试、本规格的 `spec.md`。
- 参照：前一次怎样改条款看提交 `5814de5`，改过的地方写「由搜索范围改」并链到本规格。

要点：

- 照做出来的写，不照规格抄；两边不一致的列给主会话。
- 真机清单的编号接在当时最后一个「搜」后面（`feat/context-menu` 已占搜24 至搜28）。两项的内容见规格验收最后一条；网盘那项写明要一台装了网盘的电脑，结果先写「未测」。

完成标准：

- [ ] `python3 docs/design/run.py` 没有报问题，改过的画板浅深色都看过
- [ ] `swift test --package-path Packages/Toolkit --filter '^ContractsTests\.'` 通过（含文档链接检查）
- [ ] 真机清单表格里的各组项数与合计、`docs/README.md` 的项数对得上
