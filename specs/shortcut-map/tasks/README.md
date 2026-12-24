# 全部快捷键：任务卡总览

规格见 [../spec.md](../spec.md)，画板在 `design/f_keys.py`。卡号 K01–K14。每张卡是一个能单独提交、单独回退的单元：做完能编译，自己那部分测试通过。

规格已于 2026-12-24 定稿。K01、K04、K06、K07、K08 与框架卡重合的部分并入框架卡，不重复做。

## 不打扰用户：谁跑哪些测试

用户一直在用这台电脑。应用测试以应用本身为宿主（`TEST_HOST`），一跑就会启动应用；几乎每个套件都带 `.ownsScreen`，会开窗口、抢前台。整包的 `swift test` 里也有会建窗口的套件，还有向系统注册真实按键的「系统注册」套件。所以分两类：

| | 谁跑 | 什么时候 | 跑什么 |
|---|---|---|---|
| 不碰屏幕的 | builder | 随时 | 只限下面三样 |
| 会启动应用或开窗口的 | 主会话 | 用户离开电脑时（5 分钟以上没碰键鼠）。一碰键鼠就停，结果作废重跑 | 各卡里标「统一跑」的命令；整包 `swift test`；整套 `xcodebuild … test` |

builder 只许跑这三样：

```bash
# 1. 自己这张卡的包内测试，按测试目标名筛选（卡里写明是哪个）
swift test --package-path Packages/Toolkit --filter <测试目标名>
# 2. 三个纯检查
swift test --package-path Packages/Toolkit --filter DependencyTests
swift test --package-path Packages/Toolkit --filter WordingTests
swift test --package-path Packages/Toolkit --filter ContractsTests
# 3. 只编译，不运行
xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' build
xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' build-for-testing
```

builder **不许**跑：不带筛选的 `swift test`、任何 `xcodebuild … test`、任何会显示窗口、发送按键、打开系统设置、请求权限、读真实的系统快捷键或别的应用菜单的东西。读系统的代码都藏在可替换的读取口后面，测试喂虚构数据。

新增的测试尽量只测模型，放进**不带** `.ownsScreen` 的套件。确实要开窗口才测得到的（键盘焦点、滚动），卡里单独标出，归到统一那次。应用测试无论带不带 `.ownsScreen` 都要启动应用，都归统一那次；builder 用 `build-for-testing` 保证它们能编译。

需要真机、真权限、真按键的检查全部归 K14，在用户指定的时间做。

测试数据和文档里的快捷键、应用名一律虚构（画板、备忘录、窗格助手）。调研时在本机读到的清单不进仓库。

## 「通过」怎么算

退出码为 0，**并且**输出里有 `Test run with N tests … passed`，N 不是 0。

筛选条件一条也没匹配上时，命令照样成功：

| 写法 | 实际结果 |
|---|---|
| `swift test --filter 不存在的名字` | 警告 `No matching test cases were run`，退出码 0 |
| `xcodebuild … -only-testing:AppTests/ShortcutTests`（文件名） | `Executed 0 tests` 加 `TEST SUCCEEDED`，退出码 0 |
| `xcodebuild … -only-testing:AppTests/快捷键设置`（套件名） | 真的跑了 |

`-only-testing:` 后面只认套件的类型名。本项目的套件用中文名，文件名不管用。现有的：快捷键设置、固定按键（`ShortcutTests.swift`），功能页，权限与数据，功能管理，分层菜单、菜单栏图标（`StatusMenuTests.swift`），搜索规则、搜索面板（`SearchTests.swift`），设置框架，空宿主。本功能新建的套件名在各卡里先定好：

| 套件 | 在哪张卡 | 文件 | 带 `.ownsScreen` 吗 |
|---|---|---|---|
| 定位到快捷键 | K06 | `AppTests/RevealTests.swift` | 否 |
| 可选权限 | K07 | `AppTests/OptionalPermissionTests.swift` | 否 |
| 全部快捷键接入 | K10 | `AppTests/ShortcutMapTests.swift` | 否 |
| 暂停全局键 | K11 | `AppTests/KeyPauseTests.swift` | 否 |
| 快捷键页的说法 | K12 | `AppTests/ShortcutReasonTests.swift` | 否 |

`swift test --filter` 是按「测试目标名.套件名/用例名」加源文件名做匹配，所以写测试目标名（`KeyTextTests`）或文件名（`DependencyTests`）都行；只跑一个套件写 `'HotkeysTests\.快捷键/'`。

## 卡片表

分两类：**底座**的卡补「要框架提供的」（规格第 9 节 F1–F9），做完别的功能也能用；**功能**的卡才是新功能本身。

| 卡 | 类 | 标题 | 指派 | 依赖 | 主要改哪里 |
|---|---|---|---|---|---|
| [K01](K01-key-text.md) | 底座 | 键帽文字搬进包内，加地球仪键（F1） | sonnet | 无 | 新建 `Services/KeyText`，删 `App/Shell/KeyComboText.swift` |
| [K02](K02-system-keys.md) | 底座 | 系统快捷键来源（F2） | opus | 无 | 新建 `Services/SystemKeys` |
| [K03](K03-menu-keys.md) | 底座 | 当前应用菜单来源（F3） | opus | 无 | 新建 `Services/MenuKeys` |
| [K04](K04-hotkey-recheck.md) | 底座 | 快捷键中心重新核对（F5） | opus | 无 | `Core/Hotkeys/HotkeyCenter.swift` |
| [K05](K05-key-directory.md) | 底座 | 快捷键目录：合并、判冲突、反查（F4） | opus | K01、K02、K03 | 新建 `Services/KeyDirectory` |
| [K06](K06-host-reveal.md) | 底座 | 定位到设置里的某一行（F6） | opus | K01、K07 | `Contracts/HostServices.swift`、`App/ShortcutSettings`、`TapSettingsWindow.swift` |
| [K07](K07-optional-permission.md) | 底座 | 可选权限（F7） | opus | 无 | `Contracts/Manifest.swift`、功能页、权限与数据页 |
| [K08](K08-floating-panel.md) | 底座 | 面板外壳（F8） | sonnet | 无 | `Shared/Look/FloatingPanel.swift` |
| [K09](K09-shortcuts-map.md) | 功能 | 「查快捷键」组件与面板 | opus | K01、K05、K06、K07、K08 | 新建 `Plugins/Shortcuts/Map` |
| [K10](K10-registration.md) | 功能 | 登记与接线（F10） | opus | K04、K05、K06、K09 | `App/Composition`、`Categories.swift` |
| [K11](K11-key-lookup.md) | 功能 | 按键查找（F9） | opus | K06、K10 | `Contracts/HostServices.swift`、`Plugins/Shortcuts/Map` |
| [K12](K12-shortcuts-page.md) | 底座 | 快捷键页改用目录的说法，加面板入口 | opus | K06、K10 | `App/ShortcutSettings`、侧栏 |
| [K13](K13-spec-sync.md) | 文档 | 同步两份规格，登记画板 | sonnet | 规格定稿；工作区里别人暂存的规格改动提交之后 | `specs/native-toolkit`、`specs/interface`、`design/run.py` |
| [K14](K14-acceptance.md) | 验收 | 真机补测与整体验收 | opus | K10、K11、K12 | 只写验收记录 |

K11 对应开放问题 3，K12 里的侧栏三角对应开放问题 4，K12 里的「更多」菜单入口对应开放问题 8。用户否掉哪一个，就不做哪一部分，其余不受影响。

## 依赖图

```mermaid
flowchart LR
    K01 --> K05
    K02 --> K05
    K03 --> K05
    K01 --> K06
    K07 --> K06
    K01 --> K09
    K05 --> K09
    K06 --> K09
    K07 --> K09
    K08 --> K09
    K04 --> K10
    K05 --> K10
    K06 --> K10
    K09 --> K10
    K06 --> K11
    K10 --> K11
    K06 --> K12
    K10 --> K12
    K10 --> K14
    K11 --> K14
    K12 --> K14
    K13
```

## 并行分组

| 批 | 可以同时做的卡 | 说明 |
|---|---|---|
| 1 | K01、K02、K03、K04、K07、K08 | 互不依赖，互不碰同一个文件。K02、K03 不依赖 K01：它们的条目里是「键加一个 `usesGlobe`」，由 K05 合成带地球仪位的键 |
| 2 | K05、K06 | K05 等 K01、K02、K03；K06 等 K01（都要改 `ShortcutModel.swift`）和 K07（要读可选权限的用途） |
| 3 | K09 | |
| 4 | K10 | |
| 5 | K11、K12 | K11 改组件和契约，K12 改快捷键页，文件不重叠 |
| 任意 | K13 | 只动文档和 `design/run.py`，与代码卡无交集 |
| 最后 | K14 | 等用户指定时间 |

每一批做完，主会话在用户离开电脑时把这一批标「统一跑」的命令跑一遍，通过了才提交这一批里涉及应用层的卡。只动包内、且自己那部分测试已通过的卡（K02、K03、K05、K08）不必等。

## 会被多张卡碰的文件

| 文件 | 哪些卡 | 怎么办 |
|---|---|---|
| `Packages/Toolkit/Package.swift` | K01、K02、K03、K05、K09 各要加行 | 串行集成文件。builder 不改；每张卡里写明要加的行，主会话派卡前加好 |
| `App/Composition/Composition.swift`、`Plugins.swift` | K06、K10、K11 | 同上，主会话加 |
| `Packages/Toolkit/Sources/Core/Contracts/HostServices.swift` | K06、K11 | 都是在末尾新增，K11 排在 K06 之后 |
| `App/ShortcutSettings/ShortcutModel.swift` | K01、K06、K12 | 依次做：K01 → K06 → K12 |
| `App/ShortcutSettings/ShortcutsPage.swift` | K06、K12 | 依次做：K06 → K12 |
| `Packages/Toolkit/Tests/ContractsTests/DependencyTests.swift` | 新目标可能要登记进它的清单 | 哪张卡新建目标，哪张卡负责让它通过；只加自己的目标 |

工作区里现在有别人暂存、还没提交的改动（界面改版的接线与规格同步）。所有卡都不许碰暂存区，不许 `git stash`、`git reset`、`git checkout`。K13 要改的规格文件正在那批改动里，所以排在它们提交之后。
