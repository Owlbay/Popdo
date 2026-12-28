# 全部快捷键：任务卡总览

规格见 [../spec.md](../spec.md)，画板在 `docs/design/f_keys.py`。卡号 K01–K15。每张卡是一个能单独提交、单独回退的单元：做完能编译，自己那部分测试通过。

规格已于 2026-12-24 定稿，同日与[框架扩展设计](../../native-toolkit/design/framework.md)对齐。框架卡 F01 至 F12 在 [specs/native-toolkit/tasks](../../native-toolkit/tasks)。现在的情况：

- **不再派**：K01、K04、K06、K07、K08，由框架卡完成。卡里只留一张对照，写明没覆盖的部分归谁。
- **已写好**：K02、K03。
- **要做**：K05、K09 至 K15，共八张。

## 不打扰用户：测试怎么跑

用户一直在用这台电脑。测试一律用主会话给的两个脚本跑，不直接敲 `swift test` 或 `xcodebuild … test`。脚本的路径由主会话在派卡时给出：

```bash
pkgtest.sh <工作目录> [--filter 测试目标名]                  # 包内测试
apptest.sh <工作目录> [-only-testing:AppTests/套件名 …]     # 先编译应用和应用测试，再跑
```

| | 谁跑 | 什么时候 |
|---|---|---|
| 不显示窗口的 | 谁都可以 | 随时 |
| 标了 `.ownsScreen` 的应用套件；会建窗口、发按键、向系统注册按键的包内测试目标 | 主会话 | 用户离开电脑时（5 分钟以上没碰键鼠）。一碰键鼠就停，结果作废重跑 |

是哪一类由脚本自己分辨：

- 应用测试看套件声明那一行有没有 `.ownsScreen`，所以 `@Suite` 与类型名写在同一行。
- 包内测试按整个测试目标算，筛选要写**测试目标名**。依赖方向与用词检查都在 `ContractsTests` 里，写 `--filter ContractsTests`；写 `DependencyTests` 这类文件名会被当成要屏幕。`HotkeysTests` 一直算要屏幕。
- 新写的包内测试里不要出现建窗口、显示窗口、发按键、碰系统剪贴板的调用，否则整个目标都要等用户离开才能跑。面板照 `Tests/LookTests/FloatingPanelTests.swift` 的写法测，排版用 `Offscreen`。
- **退出码 75**：编译通过，但这一项要屏幕而用户正在用电脑，没有执行。builder 把它写进报告，不要等，也不要想办法绕过，由主会话补跑。

builder **不许**：发送按键、打开系统设置、请求权限、读真实的系统快捷键或别的应用的菜单。读系统的代码都藏在可替换的读取口后面，测试喂虚构数据。

新增的测试尽量只测模型，放进**不带** `.ownsScreen` 的套件。确实要开窗口才测得到的（键盘焦点、滚动），卡里标「要屏幕」。需要真机、真权限、真按键的检查全部归 K14，在用户指定的时间做。

测试数据和文档里的快捷键、应用名一律虚构（画板、备忘录、窗格助手）。调研时在本机读到的清单不进仓库。

## 「通过」怎么算

退出码为 0，**并且**输出里有 `Test run with N tests … passed`，N 不是 0。退出码 75 不算通过。

筛选条件一条也没匹配上时，命令照样成功，那也不算通过。`-only-testing:` 后面只认套件的类型名，本项目用中文名，写文件名一条也不跑。现有的：快捷键设置、固定按键（`ShortcutTests.swift`），功能页，权限与数据，功能管理，分层菜单、菜单栏图标（`StatusMenuTests.swift`），搜索规则、搜索面板（`SearchTests.swift`），设置框架，空宿主。其中只有「搜索规则」不要屏幕。本功能新建的套件名在各卡里先定好：

| 套件 | 在哪张卡 | 文件 | 带 `.ownsScreen` 吗 |
|---|---|---|---|
| 全部快捷键接入 | K10 | `AppTests/ShortcutMapTests.swift` | 否 |
| 快捷键页的说法 | K12 | `AppTests/ShortcutReasonTests.swift` | 否 |
| 定位到快捷键 | K12 | `AppTests/RevealTests.swift` | 否 |

## 卡片表

「键 1」至「键 10」是规格第 9 节的编号，F 开头的都是框架卡。

| 卡 | 类 | 标题 | 状态与指派 | 依赖 | 主要改哪里 |
|---|---|---|---|---|---|
| [K01](K01-key-text.md) | 底座 | 键帽文字搬进包内，加地球仪键（键 1） | 由 F01 完成；余下归 K05、K12 | — | — |
| [K02](K02-system-keys.md) | 底座 | 系统快捷键来源（键 2） | 已写好 | 无 | `Services/SystemKeys` |
| [K03](K03-menu-keys.md) | 底座 | 当前应用菜单来源（键 3） | 已写好 | 无 | `Services/MenuKeys` |
| [K04](K04-hotkey-recheck.md) | 底座 | 快捷键中心重新核对（键 5） | 由 F09 完成；余下归 K10 | — | — |
| [K05](K05-key-directory.md) | 底座 | 快捷键目录：合并、判冲突、反查（键 4）；键盘布局收成一处 | opus | F01、F03、K02、K03 | 新建 `Services/KeyDirectory`、`Contracts/KeyLayout.swift` |
| [K06](K06-host-reveal.md) | 底座 | 定位到设置里的某一行（键 6） | 由 F01、F06、F09 完成；余下归 K12、K09 | — | — |
| [K07](K07-optional-permission.md) | 底座 | 可选权限（键 7） | 由 F01、F06、F08 完成；余下归 K09、K10 | — | — |
| [K08](K08-floating-panel.md) | 底座 | 面板外壳（键 8） | 由 F02 完成；余下归 K09 | — | — |
| [K09](K09-shortcuts-map.md) | 功能 | 「查快捷键」组件与面板 | opus | K05、F01、F02 | 新建 `Plugins/Shortcuts/Map` |
| [K10](K10-registration.md) | 功能 | 登记与接线（键 10） | opus | K05、K09、F03、F04、F06、F08、F09 | `App/Composition`、`HotkeyCenter.recheck()` |
| [K11](K11-key-lookup.md) | 功能 | 按键查找（键 9 的面板这一边） | opus | K10、F09 | `Plugins/Shortcuts/Map` |
| [K12](K12-shortcuts-page.md) | 底座 | 快捷键页改用目录的说法，补齐定位，加面板入口 | opus | K10、F06、F09 | `App/ShortcutSettings`、侧栏 |
| [K13](K13-spec-sync.md) | 文档 | 同步两份规格，登记画板 | sonnet | 规格定稿；工作区里别人暂存的规格改动提交之后 | `specs/native-toolkit`、`specs/interface`、`docs/design/run.py` |
| [K14](K14-acceptance.md) | 验收 | 真机补测与整体验收 | opus | K10、K11、K12、K15 | 只写验收记录 |
| [K15](K15-hidden-fixed-keys.md) | 目录 | 没列出的固定按键也说得清是谁的 | opus | K10、K11、K12 | 见卡 |

K11 对应开放问题 3，K12 里的侧栏三角对应开放问题 4，K12 里的「更多」菜单入口对应开放问题 8。用户否掉哪一个，就不做哪一部分，其余不受影响。

## 交给框架补的

下面两条本功能的卡都不能改，已写进 [F06](../../native-toolkit/tasks/F06-settings.md) 的完成标准。细节在 [K07](K07-optional-permission.md) 的对照表。

| 补什么 | 不补的后果 |
|---|---|
| 「权限与数据」页：一种权限只被当作可选用到时，不该算需要处理 | 问过辅助功能没给时，那一页会算需要处理。K10 有一条用例守着 |
| 同一个权限在一个组件里既必需又可选时，按必需算 | 会当成可选，不提醒。现在没有组件这样写，看不出差别 |

## 依赖图

灰底的是框架卡或已写好的卡。

```mermaid
flowchart LR
    F01:::done --> K05
    F03:::done --> K05
    K02:::done --> K05
    K03:::done --> K05
    F01 --> K09
    F02:::done --> K09
    K05 --> K09
    K05 --> K10
    K09 --> K10
    F03 --> K10
    F04:::done --> K10
    F06:::done --> K10
    F08:::done --> K10
    F09:::done --> K10
    K10 --> K11
    F09 --> K11
    K10 --> K12
    F06 --> K12
    F09 --> K12
    K10 --> K14
    K11 --> K14
    K12 --> K14
    K12 --> K15 --> K14
    K13
    classDef done fill:#ddd,stroke:#999
```

## 并行分组

| 批 | 可以同时做的卡 | 等什么 |
|---|---|---|
| 1 | K05 | F01、F03。先提交「键盘布局收成一处」，再做目录 |
| 2 | K09 | K05、F02。宿主能力用替身，不等 F06、F08、F09 |
| 3 | K10 | K09，以及 F04、F06、F08、F09 |
| 4 | K11、K12 | K10。K11 只改组件，K12 只改快捷键页，文件不重叠 |
| 任意 | K13 | 只动文档和 `docs/design/run.py`，与代码卡无交集 |
| 最后 | K14 | 等用户指定时间 |

每张卡里「要屏幕」的命令由主会话在用户离开时补跑，通过了才提交涉及应用层的卡（K10、K12）和改了 `HotkeyCenter` 的部分。只动包内、自己那部分测试已通过的卡（K05、K09、K11）不必等。

## 会被多张卡碰的文件

| 文件 | 哪些卡 | 怎么办 |
|---|---|---|
| `Packages/Toolkit/Package.swift` | K05、K09 | 框架约定「全部快捷键」的目标一次加入。主会话派 K05 前把 `KeyDirectory`、`ShortcutsMap` 和两个测试目标连同占位文件一起加好，builder 不改 |
| `App/Composition/Plugins.swift` | K10 | 主会话加 |
| `Contracts/KeyLayout.swift`（新建）、`Contracts/KeyCombo+Text.swift` | K05 | 契约目录归 F01。F01 合入之后，由主会话放行这两个文件，别的契约文件不许碰 |
| `Core/Hotkeys/HotkeyCenter.swift` | F09，之后 K10 | F09 合入之后才动，只碰 `recheck()` |
| `App/ShortcutSettings/` | F09，之后 K12 | 同上 |
| `App/Settings/` 里组装侧栏的一处 | F06、T06、T08，K12 | 只传一个值，由主会话放行或代改 |
| `Packages/Toolkit/Tests/ContractsTests/DependencyTests.swift` | 新目标可能要登记进它的清单 | 哪张卡新建目标，哪张卡负责让它通过；只加自己的目标 |

工作区里现在有别人暂存、还没提交的改动（界面改版的接线与规格同步）。所有卡都不许碰暂存区，不许 `git stash`、`git reset`、`git checkout`。K13 要改的规格文件正在那批改动里，所以排在它们提交之后。
