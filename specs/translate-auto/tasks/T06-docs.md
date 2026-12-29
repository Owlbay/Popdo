# T06 写回上级规格，补真机清单
指派：sonnet　　依赖：T01 至 T05

背景：收尾。把这份规格改掉的旧条款写回去，把只能在真机上确认的列进清单。

范围：
- 改：`specs/native-toolkit/spec.md`（TRN-01、SVC-05、HIS-02）、`specs/native-toolkit/design/translate.md`（规则 4、「何时开始」表、5.5 节与安全一节）、`specs/free-translation/spec.md`（约束第一条）——逐条照本规格「对现有条款的修订」一表，只改表里列的；`docs/status/device-tests.md`（新增条目并更新进度表的数量，都标没测）；`docs/README.md`（规格索引加一行）；`Plugins/Translate/Panel/PanelComponent.swift` 里那句「`effects` 为空是有意的」的注释补上取词的说明。
- 不许碰：别的条款；任何实现代码。
- 真机条目照规格验收标准最后一条列的场景写，每条有「做」和「应看到」。

完成标准：
- [ ] `make check` 通过
- [ ] `git diff --stat` 里只有上面列的文件
