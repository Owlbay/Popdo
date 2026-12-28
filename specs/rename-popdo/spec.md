# 全部改名为 Popdo
状态：已定稿（2026-12-25）。项目改名（T01、T03）2026-12-26 已合入 `main`；同日用户要求写搬数据的脚本（T02）。换新版（T04）等用户开口。

## 目标

- 给用户：中英文名都换成 Popdo（原来是「一下」和 Tap）。换到新版后，设置、快捷键、剪贴板历史都还在。
- 给开发：工程、模块、应用标识、数据目录只有 Popdo 一个名字，不再有 MacToolkit、Tap 两个旧名。
- 做完后：`/Applications/Popdo.app` 能用，旧数据已搬过去；旧版和旧数据留到用户确认没问题再删。

## 非目标

- 不改功能、界面布局、图标。
- 不改组件 ID、动作 ID、设置内容的格式。
- 不改 Swift 包名 `Toolkit` 和 `Packages/Toolkit` 目录：它说的是用途，不是产品名。
- 不在应用里加长期的迁移代码（决策 1）。
- 不改本机的仓库文件夹名（开放问题 2）。
- 不做上架、公证、注册商标和域名。

## 约束

- **与其他分支错开**：改名先在独立分支上做，不合入集成分支。其他分支都合入以后，在最新代码上重新运行 `rename.py`，不去合并旧的改名提交，这样不用逐个文件解冲突。所有功能分支都从 `feat/capture-mvp` 切出，它就是现在的集成分支；`main` 只有最初的文档。
  - 合入改名之前，`git for-each-ref --no-merged feat/capture-mvp --format='%(refname:short)' refs/heads` 只剩本任务的分支，或用户点名不再要的。2026-12-25 查到 18 条未合入。
  - 其他工作区里没提交的改动，由用户确认已提交或不要了。
- 重新运行、检查到合入这段时间不开新的功能分支。改名涉及一百多个文件，并行改动必然冲突。
- 任何一步都不能让用户的数据只剩一份正在改动的。先复制、核对，再切换，最后才删。
- 数据脚本、测试不输出设置的值、剪贴板内容或密钥，只报键名、数量、大小和是否一致。
- 会弹窗或抢键盘的测试只在用户离开电脑时跑。
- 退出旧版、移走旧版、删旧数据，各自先问用户。不用 `tccutil`（沿用 interface 规格 U19）。

## 设计

### 1 新旧名字对照

| 用在哪 | 旧 | 新 |
|---|---|---|
| 中文显示名 | 一下 | Popdo（用户 2026-12-25 改定，已随新图标合入） |
| 英文名、外接请求的 `User-Agent` | Tap | Popdo |
| 安装包 | `/Applications/一下.app` | `/Applications/Popdo.app` |
| `PRODUCT_NAME`、可执行文件、模块、target、scheme、工程文件 | MacToolkit | Popdo |
| 系统「服务」菜单的 `NSPortName` | MacToolkit | Popdo（必须等于可执行文件名，否则菜单项点了没反应） |
| 应用标识 | `local.mactoolkit.app` | `local.popdo.app`（决策 10） |
| 测试包标识 | `local.mactoolkit.app.tests` | `local.popdo.app.tests` |
| 数据目录与锁 | `Application Support/local.mactoolkit.app/` | `Application Support/local.popdo.app/` |
| 钥匙串服务名 | `local.mactoolkit.app.providers` | `local.popdo.app.providers` |
| 日志、路标的 subsystem | `local.mactoolkit.app` | `local.popdo.app`（应用与 StageCheck 两边一起改，否则读不到路标） |
| 队列名、测试剪贴板名等 | `local.mactoolkit.*`、`MacToolkitTests-` | `local.popdo.*`、`PopdoTests-` |
| 保存中的临时文件 | `.MacToolkit-<UUID>.partial` | `.Popdo-<UUID>.partial` |
| 环境变量 | `MACTOOLKIT_*`，多语言若已合入还有 `TAP_LANGUAGE` | `POPDO_*` |
| 热键内部标记 | `MTKT`（`0x4D54_4B54`） | `PPDO`（`0x5050_444F`） |
| 设置窗类型、窗口记录名 | `TapSettingsWindow`、`tapSettings` | `PopdoSettingsWindow`、`popdoSettings` |

应用标识已定，全仓库照它写。

### 2 旧数据怎么处理

2026-12-25 在用户电脑上只读查到的情况；开工时重查一遍。

| 数据 | 现状 | 处理 |
|---|---|---|
| 设置 | 7 项 `preferences.*`，内容里没有旧标识 | 原样复制 |
| 剪贴板历史 | 12 MB，数据库、原图、缩略图 | 整个目录复制并核对 |
| 文件搜索索引 | 21 MB，可以重建 | 一起复制，省去重建 |
| 设置窗位置 | `NSWindow Frame tapSettings` | 复制，键名改成新的窗口记录名 |
| 「问过权限没有」 | `host.askedPermission.*` | **不复制**，原因见下 |
| 系统文件面板的记录、旧设置窗位置 | `NSNavPanel*`、`NSOSP*`、`NSWindow Frame settings` | 不复制，系统会重建或早已不用 |
| 服务密钥 | 钥匙串里没有 | 不搬（决策 5） |
| 系统权限 | 系统按应用标识和签名记 | 搬不了，用到时重新允许 |
| 开机启动 | 系统按应用记 | 搬不了，旧版里先关，新版里再开 |
| 缓存 | 136 KB，系统生成 | 不搬 |
| 测试留下的 `local.mactoolkit.tests*` 等 | 不是用户数据 | 不动，另行清理 |

**为什么不能复制「问过权限没有」**　应用据此决定是请系统弹窗，还是直接打开系统设置（`SystemPermissions.request`）。对新标识来说系统还没问过。照搬的话会跳过系统的第一次询问，用户被带到系统设置，那里却可能还没有这个应用。

### 3 搬数据的步骤

一次性脚本 `specs/rename-popdo/migrate.py`，只用系统自带的 `/usr/bin/python3`（3.9）和标准库。

```mermaid
flowchart TD
  A[关掉旧版的开机启动，退出旧版] --> B{拿得到旧版的锁?}
  B -- 否 --> X[停止：旧版还在运行]
  B -- 是，一直占着 --> C{新位置已有数据或设置?}
  C -- 是 --> Y[停止：不覆盖]
  C -- 否 --> D{有不认识的设置项，或链接等特殊文件?}
  D -- 是 --> Z[停止：列出是哪些，先归类]
  D -- 旧设置读不出或一项都没有 --> V[停止：不当成没有设置]
  D -- 否 --> E[复制到新位置旁边的临时目录]
  E --> F{逐个文件比对，数据库自检}
  F -- 不一致 --> W[删临时目录，停止]
  F -- 一致 --> G[写入设置并读回比对]
  G --> H[临时目录改名为正式目录]
  H --> I[打开新版，用户检查]
  I -- 好用 --> J[用户同意后删旧数据]
  I -- 有问题 --> K[退回旧版]
```

**命令**

| 命令 | 做什么 |
|---|---|
| `migrate.py check` | 只看不改：列出会搬什么、会跳过什么、能不能开始 |
| `migrate.py run` | 搬一次。任一步失败或被 ⌃C 中断，就把自己写的撤掉，旧数据不动，退出码非 0 |
| `migrate.py verify` | 再比一次新旧两份。要在打开新版之前跑，打开后新数据会继续变 |

`--library <目录>` 指定替身的「资源库」，测试只用它；不给时才碰用户真实的 `~/Library`。真实设置经系统的 `defaults export / import` 按标识读写，不直接改 plist 文件：系统有自己的缓存，直接改可能被盖回去。

**设置项的归类**　三张清单写在脚本里：

- 复制：`preferences.*`、`preferences-backup.*`、`host.welcomed`、`NSWindow Frame tapSettings`（换名）、`AppleLanguages`（多语言上线后的语言选择）。
- 不复制：`host.askedPermission.*`、`NSNav*`、`NSOSP*`、`NSWindow Frame settings`。
- 两边都没有的：停止并列出键名。等待合并的分支可能会加新设置，不能悄悄丢掉。

**设置读不出时**　设置文件坏了，系统的 `defaults` 会当它是空的，也不报错。所以脚本另外检查两边的设置文件能不能解析；旧数据在、却没有一项可搬的设置时也停下，不报成功。

**核对**　每个文件的相对路径、大小、SHA-256、权限都一致；数据库另跑 `PRAGMA integrity_check`。打开数据库会改动它的附属文件，所以自检另拷一份来开，查完就删；正式的那份与旧数据保持逐字节一致，`verify` 才比得出来。搜索索引损坏后留下的 `.bad` 不自检，照搬。

**撤不干净的情况**　脚本被强行结束或断电时来不及撤，会留下 `Application Support/local.popdo.app.migrating`，新标识下也可能已写入设置。再次运行会停下并说出留下的是什么，确认后手动清掉再来。旧数据在这种情况下同样没有动过。

### 4 换新版的顺序

```text
构建并检查签名 → 问用户 → 旧版里记下并关掉「登录时打开」→ 退出旧版
→ check → run → verify → 旧版移到废纸篓 → 装 Popdo.app → 打开
→ 用户检查，按需重新开权限和「登录时打开」
→ 用几天没问题 → 再问用户 → 删旧数据
```

例：用户原来用 ⌃⌘S 截图，历史里有 200 条。换完后按 ⌃⌘S 仍是截图，历史仍是 200 条；第一次截图时系统会再问一次录屏权限，允许后照常使用。

**退回旧版**　退出新版，把废纸篓里的「一下.app」放回去打开。旧数据一直没动，所以能直接用；换版后新产生的内容不会带回旧版。

**为什么不长期留着旧数据**　里面有剪贴板历史。用户在新版里清空历史时，清不到旧的那份。

## 已拍板决策

| # | 决策 | 理由 |
|---|---|---|
| 1 | 用一次性脚本搬数据，不写进应用（默认，可改） | 应用没有发布过，仓库也没有远端，按现有信息只有这台电脑装过。写进应用就要一直带着只用一次的代码 |
| 2 | 复制，不移动 | 旧版随时能退回；出错时旧数据还是完整的 |
| 3 | 新位置已有东西就停，不合并 | 两份历史和设置没有可靠的合并办法 |
| 4 | 遇到不认识的设置项就停 | 宁可多问一次，也不悄悄丢设置 |
| 5 | 密钥不搬，到时若有就在新版里重填（默认，可改） | 现在一把都没有。未用固定证书签名的新版去读旧密钥，系统多半会逐把询问；用脚本搬又会多一处接触明文 |
| 6 | 代码改名放在一个提交里 | 工程名、模块名、测试的导入互相牵连，拆开后中间的提交编译不过 |
| 7 | 历史记录里的旧名不改 | 验收报告、修订记录、调研实测写的是当时的事实 |
| 8 | 包测试「界面用词」继续禁止「MacToolkit」，去掉临时文件名的例外 | 防止旧名字又写回界面；新的临时文件名里没有旧名 |
| 9 | 安装包叫 `Popdo.app`，应用里也显示 Popdo（用户 2026-12-25 改定） | 文件名用英文，命令行和以后发布都省事 |
| 10 | 应用标识用 `local.popdo.app`，不注册域名（用户定） | 现在只自己用，标识不需要对应真实域名。以后公开发布若要换，再搬一次数据 |
| 11 | 改名做成可以反复运行的脚本 `rename.py` | 还有 18 条分支没合并，改名之后多半要在最新代码上再做一遍 |

本规格定稿后，替代 `specs/interface/spec.md` 中「英文 Tap」和「不改 bundle id、PRODUCT_NAME、target、scheme、模块名、数据目录、锁路径」两条，由 T03 记进修订表。

## 开放问题

| # | 问题 | 不决定时的默认 |
|---|---|---|
| 1 | 除了这台电脑，还有别人装过吗？有的话，决策 1 要改成由应用自动搬 | 没有 |
| 2 | 本机文件夹 `MacToolkit` 要不要也改名？改了以后，工作区路径、编辑器和 AI 会话的记录都会断开 | 这次不改；等旧工作区清理完再单独做 |

## 验收标准

- [ ] A1 运行 `git grep -niE 'mactoolkit|MTKT|0x4D54_4B54' -- App AppTests Config Packages Popdo.xcodeproj`，期望只剩 `WordingTests.swift` 里的禁用词和它的说明。
- [ ] A2 运行 `git grep -nE '\bTap\b|TapSettings|tapSettings|TAP_' -- App AppTests Config Packages docs/design README.md`，期望没有作产品名的（手势、录音接口的 tap 不算，逐条记明）。
- [ ] A3 运行 `cd Packages/Toolkit && swift test`，期望全部通过。
- [ ] A4 运行 `xcodebuild -scheme Popdo -destination 'platform=macOS,arch=arm64' test`，期望全部通过。
- [ ] A5 读取 Release 产物的 `Info.plist`，期望标识是新标识、可执行文件是 `Popdo`、显示名是 Popdo、各项服务的 `NSPortName` 都是 `Popdo`。
- [ ] A6 运行 `/usr/bin/python3 -m unittest discover -s specs/rename-popdo -p 'test_*.py'`，期望全部通过，且用户真实的 `~/Library` 没有变化。
- [ ] A7 真机上 `migrate.py run` 之后、打开新版之前运行 `migrate.py verify`，期望退出码 0，旧数据与搬之前逐个文件一致。
- [ ] A8 打开新版：剪贴板历史条数、功能开关、快捷键、外观与旧版一致；没有再出现首次使用页。
- [ ] A9 第一次截图时系统询问录屏权限；允许后（系统要求时重新打开应用）截图成功。
- [ ] A10 在文本编辑里选中文字，「服务」菜单里的「翻译所选文字」「钉住所选文字」点了有反应。
- [ ] A11 用户确认后，旧版和旧数据都已删除，新版重新打开仍正常。

## 任务

见 [tasks/README.md](tasks/README.md)。
