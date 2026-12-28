# 调研附录

2026-12-25 整理，代码对照提交 `789d0d9`。各家做法来自公开文档。Cometixy 1.1.0 装在本机，早先只在它的界面里试过按文件名查找（见 `docs/research/07-file-index.md`），这次没有启动、反编译，也没读它的数据。

## 同类怎么做

| | Cometixy | HapiGo | Alfred | LaunchBar | Raycast |
|---|---|---|---|---|---|
| 应用与文件分开 | 官网没写；演示里有 `folder:` `file:` | 分应用、文档、默认搜索，可只搜一类 | 默认结果精简，空格放宽到文件 | 按来源索引 | 另有「搜索文件」命令 |
| 进文件夹 | 输 `~/` 逐级浏览，按键没写 | → 或 Tab | 回车或 ⌘↓ | → 或空格 | ⌘⌥↓ |
| 返回上级 | 没写 | ← 或 ⇧Tab，或连续退格 | ⌫ | ← | ⌘⌥↑ |
| 直达第几条 | ⌘ 数字 | ⌘ 数字 | ⌘ 数字 | | |
| 动作 | 按 →；打开方式、预览、拷贝到、移动到、复制路径、废纸篓、暂存区（付费） | 底部动作栏；含隔空投送、移动、拷贝、废纸篓、终端 | 动作面板，可对任意选中内容用 | 动作最全，含改名、替身 | ⌘K，可搜动作 |
| 过滤缓存 | 没写；论坛有人提需求 | 自动排除 `node_modules` | | | `node_modules`、`.venv`、各工具缓存；默认照 `.gitignore` |

来源：[Cometixy](https://find.cometix.dev/)、[HapiGo 浏览](https://docs-cn.hapigo.com/baisc/filenavigation)、[HapiGo 界面](https://docs-cn.hapigo.com/baisc/ui)、[Alfred 速查](https://www.alfredapp.com/help/getting-started/cheatsheet/)、[LaunchBar 浏览](https://help.obdev.at/resources/launchbar/help/Browsing.html)、[Raycast 文件搜索](https://manual.raycast.com/file-search)。

从别人踩过的坑学到的：

- 退格要先删字，删空了才退上一级（Alfred 4.1.1 修过）。
- 扫描提示不准就没人信（Raycast、HapiGo 都修过一直转圈）。
- 以斜杠结尾的搜索容易和路径混淆（Raycast 2.14 修过）。
- 系统的「最近使用」记录不稳，自己记才可靠（LaunchBar 多次随系统更新失灵）。

## 现在的问题（读代码得出，没有运行）

| 问题 | 在哪 |
|---|---|
| 四类结果按级别混成一列，文件夹与文件只靠图标分 | `App/Shell/Search/SearchModel.swift:245-249` |
| 文件夹与文件共用 200 个名额，最后列 50 条，没有说明 | `Files/Merge.swift:110-137` |
| 「只在这里搜索」后没写字，只列出这个目录自己 | `Files/FileSource.swift:53-54` |
| 退格会去掉整个目录标签，不是回上一级 | `App/Shell/Search/SearchModel.swift:154-158` |
| 个人目录里的完整路径粘进来必然搜不到；带空格的在哪都不行 | `Common/FileQuery.swift:64-93`、`Files/Merge.swift:46-55` |
| `ext:pdf` 末尾没打空格就进目录，后缀悄悄丢掉 | `Files/FileSource.swift:180-181` |
| 动作失败时面板已经收起，失效提示看不到，词也没了 | `App/Shell/Search/SearchPanel.swift:223-242` |
| 预览不经过执行前复核 | `App/Shell/Search/SearchPanel.swift:286` |
| 扫描时开着的面板不会补进新扫到的文件 | `App/Shell/Search/SearchModel.swift:161-168` |
| 聚焦关着又没加目录时，提示排在列表最末；只打一个字母直接说没有结果 | `Files/FileSource.swift:57-73` |
| 动作层不滚动、不能筛选，有预览时约 5 个就到顶 | `App/Shell/Search/SearchView.swift:153-171` |
| 面板接收拖入时不看来自哪里，加拖出会盖住自己 | `App/Shell/Search/SearchPanel.swift:193-210` |
| 规则只看名称，认不了「旁边有工程文件」 | `Common/ExcludeRule.swift:62-74` |
| 用户的规则与默认规则混存，升级拿不到新规则 | `Common/FilesSettings.swift` |

## 量过的

| 量 | 数 | 怎么量的 |
|---|---|---|
| 本仓库照现行规则进索引 | 25,674 项，`build` 之下 24,282 项 | 照现行规则模拟计数 |
| 开发文件夹（含本仓库） | 35,064 项，`build` 与 `dist` 占约 71% | 同上 |
| 不挡隐藏文件夹时本仓库 | 约 220 万项 | 同上 |
| 每条占用 | 116 至 143 字节 | 合成库与 T21 规模测试 |
| 1000 个直接子项按类计数 | 0.82 毫秒 | 合成库，内存缓存里 |
| 10 万行里按名称找 100 个候选文件夹 | 3.6 毫秒 | 同上 |

本仓库的 `build` 里不全是缓存，还有设计稿与两个脚本，所以不能因为旁边有 Xcode 工程就整个略过；真正的缓存是里面含 `ModuleCache.noindex` 的两个文件夹。

系统事件流的排除清单最多 8 条，且要传相对卷根的路径；传绝对路径返回成功但不起作用（本机 macOS 27.3 试过一次）。数量太少，本轮不用。

## 规则的依据

只收官方文档写明，或 [asimov](https://github.com/AsimovMac/asimov)、[kondo](https://github.com/tbillington/kondo)、[npkill](https://github.com/voidcosmos/npkill) 三个清理工具之一收录的。第二个人核对后改过这些：

| 原来 | 问题 | 改成 |
|---|---|---|
| 有 `pyvenv.cfg` 就整个略过 | 能在已有代码的文件夹里建环境 | 只认 `venv` 等四个名称 |
| 有 `CMakeCache.txt` 就整个略过 | 在桌面误跑一次就会落下它 | 只认构建类名称，另加受保护的文件夹 |
| Gradle 只看 `build.gradle` | 多项目工程的根目录只有 `settings.gradle` | 加上 |
| Go 只看 `go.mod` | 工作区模式只有 `go.work` | 加上 |
| 有 `ModuleCache.noindex` 就整个略过 | `xcodebuild -derivedDataPath .` 会把它落在源码里 | 里面有工程文件就不略过 |
| `dist` 整个略过 | Electron 的安装包默认就在这里 | 第一层的文件照收 |
| `.idea`、`.noindex` | 是配置或通用约定，不是缓存 | 不收 |

`CACHEDIR.TAG` 的写法见[规范](https://bford.info/cachedir/)。

## 没验证的

- Cometixy 应用本体的行为；它的按键、分组与过滤。
- 访达「显示简介」系统服务能否从别的应用调用；分享菜单能否由键盘触发。
- 应用没有完全磁盘访问时，能否把自己刚移进废纸篓的文件移回来。本机终端里读 `~/.Trash` 是被拒的。
- ⇧⌘Q 能否在系统注销之前收到。
- 云端没下载的文件取缩略图会不会触发下载。
- 规则表各行在真实开发目录里各省多少条目。T08 要量并写进报告。
