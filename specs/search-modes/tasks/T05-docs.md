# T05 条款、译名与设计稿

指派：sonnet　　依赖：T03、T04

背景：旧规格、设计稿和译名还写着五个类别与 ⌃Tab。

范围：

- 要改：`specs/native-toolkit/spec.md` 的 HST-02、APP-03；`specs/search-navigation/spec.md` 与 `specs/search-extras/spec.md` 里规格第 8 节列的几处，就地改并注明「由搜索模式改」；`specs/multilingual/glossary.md`；`docs/design/f_base.py`、`f_search.py` 的类别条与 `docs/design/boards.md`；`docs/README.md` 的规格表；`docs/status/device-tests.md` 补真机项。
- 不许碰：代码。
- 旧任务卡是当时的记录，不改。

完成标准：

- [ ] `python3 docs/design/run.py` 跑通，搜索的画板与真窗口截图一致
- [ ] `grep -rn '⌃Tab' README.md docs specs --include='*.md'` 只剩旧任务卡、本规格，以及注明已改的地方
- [ ] 规格第 8 节每一行都能指到改过的位置
