# T03 文档与设计稿改名

指派：sonnet　　依赖：T01

背景：代码已经改名，文档里的命令和英文名要跟上，否则后面的任务卡照抄会失败。

范围：

- 要改
  - 英文名 Tap：`README.md`、`docs/design/README.md`、`docs/design/brand.py`、`docs/design/names.py`、`specs/interface/spec.md`、`specs/native-toolkit/spec.md`。
  - 仍会照着执行的命令和路径：各规格、设计文档、未完成任务卡里的 `-scheme MacToolkit`、工程文件名、标识、数据目录、钥匙串名。
  - `specs/interface/spec.md` 第 1 节的对照表与安装步骤，改为指向本规格。
  - `specs/interface/revisions.md` 新增一行，记录两条旧决定被本规格替代，不改写旧行。
  - 多语言规格与任务卡：若已合入，产品名 Tap 改 Popdo、`TAP_LANGUAGE` 改 `POPDO_LANGUAGE`。
  - `docs/history/prd.html` 的标题与页头。
  - `docs/design/run.py`、`docs/design/show.py` 的旧名检查保留「MacToolkit」，不用改。
- 不许碰：产品代码；`docs/design/copy-audit.json` 的 `now` 栏；`specs/*/reports/`；`docs/research/07-file-index.md` 里的实测路径；已完成任务卡里对当时情况的叙述。

完成标准：

- [ ] 规格 A2 通过
- [ ] `git grep -n 'MacToolkit' -- '*.md' '*.html' docs/design` 剩下的每一处都属于「不许碰」、修订记录、旧名检查或本机文件夹路径，逐条列在汇报里
- [ ] 改过的 Markdown 相对链接都指向存在的文件
