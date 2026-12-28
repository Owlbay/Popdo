# C07 规格、设计文档与画板清单对齐

指派：sonnet　　依赖：无（规格定稿后）

背景：HIS-07、HIS-08 是「唯一需求依据」里的条目，改了行为就要改它（规格第 9 节的表）。

范围：

- 要改：规格第 9 节表里的文件；`docs/design/boards.md` 用 `python3 docs/design/run.py` 重新生成。
- 不许碰：代码；与本功能无关的段落。

要点：逐条照规格改，不发挥；历史记录类的段落（「核实状态」「框架裁决」、已完成的 T22 卡）不改；改动处写明日期与来源「用户 2026-12-25 要求」。

完成标准：

- [ ] `python3 docs/design/run.py` 没有超界与标签错误
- [ ] `grep -rnE "100 ?/ ?500 ?/ ?1000|100、500、1000|keepDays|三组档位" specs --exclude-dir=clipboard-unlimited` 只剩历史记录里的
