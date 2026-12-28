# P06 条款、译名与设计稿

指派：sonnet　　依赖：P04

背景：让总规格、用词表、设计稿与做出来的一致。

范围：

- 要改：`specs/native-toolkit/spec.md`（组件表、暂缓事项）；`specs/search-extras/spec.md` 第 10 节；`specs/multilingual/glossary.md`；`docs/README.md`、`README.md` 的功能表；`docs/status/device-tests.md`；`docs/design`（新建 `f_phrases.py`，在 `run.py` 里接上，重新生成 `boards.md`）。
- 不许碰：源码与测试。

要点：

- 条款照规格第 8 节，译名照第 7 节，以用户定下的为准。搜索模式的规格已在 `main` 上时，一并改它第 3 节的表；P05 没做完时，先后那一条先不写。
- 画板：搜索结果、设置页（有内容、空、读不出来）、表单，浅色与深色。内容全部虚构。
- 真机清单加：在备忘录里粘贴复制来的短语；开着历史时历史里多一条；换成英文界面看一遍。写明「没测」。

完成标准：

- [ ] `python3 docs/design/run.py` 没有报截断、超界、标签不配对
- [ ] `cd Packages/Toolkit && swift test --filter '^ContractsTests\.'` 通过（用词表检查在里面）
- [ ] 改过的文档里，相对链接都指得到文件
