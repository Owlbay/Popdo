# T07 文档与规格同步

指派：sonnet　　依赖：T04、T05、T06

背景：把这份规格里的长期规则并进项目的主规格和说明，之后主规格才是唯一依据。只改文档。

范围：
- 要改：`specs/native-toolkit/spec.md`（第 1 节的组件数与截图插件的组件列表；第 4 节加 SHF-01 至 SHF-05 一张表；8.4 节「保存什么、何时删除」加一行；9.5 节入口说明里补 `captured`；末尾「需求与任务对应表」加一行）、`specs/interface/spec.md`（第 12 节之后加一小节，写三种样式的尺寸与用词；第 2 节用词对照表加「拖放架」）、`specs/multilingual/glossary.md`（译名）、`docs/README.md`（规格表加一行）、`README.md`（功能表「截图」一行的说明）、`docs/research/hapigo.md`（「截图拖放架」那一格注明已做，链到本规格）。
- 不许碰：任何代码、翻译表、`docs/design/`（没有画板）、本规格的「已拍板决策」。
- 可参照：`specs/shortcut-map/tasks/K13-spec-sync.md`（同类的同步卡）。

要点：
- 只搬已经实现的规则，原文照抄意思，不新增需求；实现与本规格有出入的地方先报告，不自己选一边。
- 开工前 `git status` 看一眼，这几份规格有别人未提交的改动就停下报告。
- 数字要对：加上拖放架后是 8 个插件、多少个可开关组件、推荐配置开几个关几个，按 `scripts/stage-reports/combos.json` 数。

测试约束：不用跑测试。

完成标准：
- [ ] `grep -n 'SHF-0[1-5]' specs/native-toolkit/spec.md` 五条都在
- [ ] `docs/README.md`、`README.md` 里能找到「拖放架」
- [ ] 文中相对链接都指向存在的文件（逐个 `ls` 核对）
