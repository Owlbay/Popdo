# E21 条款与验收

指派：opus　　依赖：全部选了要做的卡、T16

背景：几条总规格的条款改了，要写回去；整套要从头走一遍。

范围：

- 要改：`specs/native-toolkit/spec.md` 与 `specs/native-toolkit/design/search.md`、`specs/search-navigation/spec.md` 里规格第 9 节列出的条款；`docs/design/f_search.py` 与实际不同的地方。
- 不许碰：产品代码。发现问题开新卡，不顺手改。

要点：

- 按规格第 9 节逐条改，写明出自这份规格。
- 照「验收标准」逐项跑，每项写通过、不通过或没验证及原因。
- 真机几项先等用户点头，用户离开时跑，不动用户的文件。
- 没选的可选卡，从规格的设计里移到非目标。

完成标准：

- [ ] 验收标准每一项都有结果
- [ ] `python3 docs/design/run.py` 没有超界
