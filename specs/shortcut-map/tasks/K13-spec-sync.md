# K13 同步两份规格，登记画板

指派：sonnet　　依赖：规格定稿；工作区里别人暂存的规格改动提交之后

背景：新功能在契约、权限、界面用词上各添了几样，两份总规格要跟上，否则它们不再是唯一真源。画板文件 `docs/design/f_keys.py` 已经写好，但还没登记进总的渲染脚本：几支队伍同时往同一行加东西会冲突，所以留到这张卡，由一个人串行加（规格决策 18）。

范围：

- 要改
  - `specs/native-toolkit/spec.md`：插件与组件表加「查快捷键」一行；权限表加「辅助功能（可选）：列出当前应用的快捷键」；CTL-02 补一句与面板的分工（面板只读，改键仍只有快捷键页）；KEY-02 补「占用者名称出自快捷键目录」；文末对照表加一行指向本规格。
  - `specs/native-toolkit/design.md`：目标划分里加 `SystemKeys`、`MenuKeys`、`KeyDirectory`、`ShortcutsMap`，并写明键盘布局只在 `Contracts/KeyLayout.swift` 一处读；第 6 节补三条：「重新核对」只重试失败过的、不注销已注册的；地球仪键用 `KeyDirectory` 的 `Keystroke` 表示，`KeyCombo` 不加位；系统快捷键里带地球仪键的项照常列出、不与不带的比较。`.reveal`、`.permissions`、`.shortcuts` 是框架的能力，由框架的文档写，这里不重复。
  - `specs/native-toolkit/design/framework.md`：第 5 节末尾「键 1」至「键 10」的对照表下面加一句「该规格已定稿并照此对齐」，表本身不改。
  - `specs/interface/spec.md`：用词表加「冲突」「盖住」「去修改」「系统可能在用」；第 7.2 节补可选权限那一组（三态照 7.4，不算需要处理）；第 8 节补四条：可被定位到某一行（样子与点选相同）、「更多」菜单多一项「全部快捷键」、状态表按本规格第 5 节第一张表更新、侧栏三角（开放问题 4 的结论）；新加一小节「全部快捷键面板」，只写尺寸常量（行高 36、最高 620）和「行内没有按钮，单击选中、双击前往」，并指向本规格；画板对照表加 `Keys*`。
  - `docs/design/run.py`：`PAGES` 加 `('keys','全部快捷键',f('f_keys'))`。
  - `docs/design/README.md`：文件表里加 `f_keys.py`。
  - `docs/design/boards.md`：不手改，跑脚本生成。
- 不许碰：两份规格里「已拍板决策」的内容（只增不改）；`docs/design/f_keys.py` 以外的画板文件；任何代码。
- 可参照：`specs/interface/tasks/U18-spec-sync.md` 的做法。

要点：

- 只写已经定稿的结论。开放问题里用户还没答的，不写进总规格。用户否掉的部分（按键查找、侧栏三角、「更多」菜单入口）不写。
- 规格 ID 不新编大类，条目挂在现有的 CTL、KEY、HST 下，或明确写「见 specs/shortcut-map/spec.md」。
- `python3 docs/design/run.py` 是离屏渲染，不显示窗口，可以直接跑。它会重渲全部画板并重写 `boards.md`。
- 这批文件现在有别人暂存未提交的改动。等它们提交后再动手；开工前 `git status` 看一眼，还有暂存就停下报告，不要自己处理。

完成标准：

- [ ] `python3 docs/design/run.py` 末尾输出的「超界」列表为空，没有逐张报出的问题
- [ ] `grep -c "Keys" docs/design/boards.md` 不少于 17
- [ ] `pkgtest.sh <工作目录> --filter ContractsTests` 通过，它含用词检查（「通过」的定义见 [README](README.md)）
- [ ] `grep -n "specs/shortcut-map" specs/native-toolkit/spec.md specs/interface/spec.md` 各至少一处
