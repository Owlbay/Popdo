# U18 同步 native-toolkit 规格与任务卡，加旧名扫描

指派：sonnet　　依赖：U01–U17、U20

背景：界面改完后，原来的功能规格里还写着旧名字和旧界面。按修订表改掉，并在 33 张没做的卡上标明各照哪些画板，后面的人开工时不用再对一遍。再加一条扫描测试，防止旧词以后又写回来。

## 范围

要改的文件：
- `specs/native-toolkit/spec.md`、`design.md`、`tasks/README.md`，以及 `tasks/` 下 33 张未完成的卡（T05–T09、T11–T14、T18–T41）。
- 新建 `Packages/Toolkit/Tests/ContractsTests/WordingTests.swift`，套件「界面用词」。
- `README.md`（若里面有产品名或界面叫法）。

不许碰：`App/`、`Packages/` 的产品代码（扫描出来的遗漏记进报告，由主会话决定退回哪张卡）；已完成的 8 张卡（T01–T04、T10、T15–T17）的正文；`specs/native-toolkit/reports/`；规格里与界面无关的需求。

可参照：读源码文件的扫描写法 `Packages/Toolkit/Tests/ContractsTests/DependencyTests.swift`。

## 照哪些画板

无。

## 要点

- `specs/native-toolkit/spec.md` 已定稿。本卡对它和 `design.md` 的每处改动都来自附件 [../revisions.md](../revisions.md)（规格第 14 节的修订表），不加表外的改动；表里写「不变。补：…」的只追加。用户定稿界面规格时已同意按该表修改；动手前仍告诉主会话一声。
- 不抄用词对照表。在 native-toolkit 规格的术语附近加一句，链接到界面规格第 2 节。
- 正文里描述界面的旧词（图钉、插件中心等）逐处换成新词。确实要提旧叫法的句子（如 QCK-04 的搜索别名例子）写成「旧称「插件中心」」，带「旧称」二字。
- 新增 PIN-05、WIN-15 两条需求；需求与任务对应表（native-toolkit 规格第 789 行起）补上它们。
- 任务卡总览里新增三张卡的条目：选区内识字与翻译结果、窗口布局面板、菜单栏活动状态。每条写一句范围和照哪些画板（附件 [../later-cards.md](../later-cards.md) 的末三行）。卡的正文以后用 `/spec` 写。
- 任务卡总览里另记四张待办卡，只写标题和一句范围，不排期：失败提示的就地重试、「全部保存」一次选好文件夹、恢复模式的「上次启动时出错」、诊断信息导出（规格开放问题 4；用户若决定本轮就做，由主会话另行安排）。
- 33 张卡每张加一行「照哪些画板」和「另注」，内容照 later-cards.md。卡里的旧叫法按用词对照表换。
- `design.md` 照 revisions.md 末尾「design.md」一组逐行改，并补：`Look` 目标与放行规则、U02 加的契约项、设置窗的新结构。
- 「界面用词」测试：扫 `App/` 与 `Packages/Toolkit/Sources/` 里的字符串字面量，不许出现「MacToolkit」「插件中心」「图钉」「实色遮挡」「拷贝」「停用」「启用」。白名单：`.MacToolkit-` 临时文件名、`MACTOOLKIT_` 环境变量、动作别名里的旧叫法。各处旧词都已有卡负责（测试替身的标题归 U02，`PluginCenterModel` 里的归 U12，截图、编辑里的「没有启用」归 U14、U16）；扫出遗漏就记进报告。

## 要改的现有测试

无。新增「界面用词」套件。

## 完成标准

- [ ] `grep "图钉\|插件中心\|MacToolkit 功能需求" specs/native-toolkit/spec.md | grep -vc "旧称"` 输出 0（规格 B22）。
- [ ] `grep -c "interface/spec.md" specs/native-toolkit/spec.md` 不为 0（有指向用词对照表的链接）；`grep -c "PIN-05\|WIN-15" specs/native-toolkit/spec.md` 不为 0。
- [ ] `grep -L "照哪些画板" specs/native-toolkit/tasks/T{05,06,07,08,09,11,12,13,14,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41}-*.md` 无输出。
- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过。
- [ ] `cd Packages/Toolkit && swift test` 全部通过，含「界面用词」（规格 B04）。
- [ ] 报告里逐行对照 revisions.md：每行改了哪里，或为什么没改。
