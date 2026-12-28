<p align="center"><img src="docs/assets/popdo-icon.png" width="128" alt="Popdo 的图标"></p>

# Popdo

只待在菜单栏的原生 macOS 效率工具。搜索、截图、识字、翻译这些功能各自独立，用哪个开哪个；关掉的不在后台运行。

例：读英文文档时按截图键，框选一段文字，点「翻译」，再把双语结果钉在旁边，全程不用打开主窗口。

## 功能

| 功能 | 能做什么 | 新装时 |
|---|---|---|
| 搜索 | 打开应用，找文件，逐层看文件夹，算数，开网址 | 开 |
| 截图 | 截区域、窗口、全屏，标注，钉在屏幕上 | 开 |
| 长截图 | 一边滚动一边接成一张长图 | 关 |
| 识字 | 从屏幕或图片里取字 | 开 |
| 翻译 | 用系统翻译；也可以接 DeepL、有道、谷歌、微软、小牛、LibreTranslate 或自己的模型 | 开，外接服务关 |
| 查快捷键 | 列出自己的、系统的和当前应用的快捷键，指出冲突 | 开 |
| 剪贴板历史 | 保存时间、条数、容量都可以不限，能按条件清理 | 关 |
| 录屏、录动图 | 录区域、窗口或全屏，可带系统声音和麦克风 | 关 |
| 语音输入 | 按住说话，转成文字 | 关 |
| 窗口布局 | 半屏、四角、三分之一等，可拖到边上吸附 | 关 |
| 鼠标 | 滚轮反转方向、平滑滚动，触控板不变，可以排除应用 | 关 |

界面有中文和英文，默认跟随系统；深色浅色和三套主题可选。

## 安装

需要 Apple 芯片的 Mac，macOS 15 或更新。

1. 从 [Releases](https://github.com/Owlbay/Popdo/releases) 下载压缩包，解压后把 `Popdo.app` 拖进「应用程序」。
2. 第一次打开会被系统拦下，因为安装包没有经过 Apple 公证。到「系统设置 › 隐私与安全性」，在下方点「仍要打开」。
3. 第一次打开会让你选想用的功能，之后它只在菜单栏，没有程序坞图标。录屏、辅助功能、麦克风等权限用到时才会问。

更新版本后，系统可能要你重新允许这些权限。

## 遇到问题

- **滚轮滚不动**：点菜单栏图标，在「全部工具」里点一下「调整鼠标滚动」，去掉勾；或退出 Popdo。只有某个应用滚不动时，把它加进「设置 › 鼠标 › 不调整的应用」。
- **打不开或不正常**：按住 Shift 打开 Popdo，会进入恢复模式：功能都不运行，可以去设置里关掉有问题的那个，再正常启动。

真机上还有很多没有测过，见[能力测试清单](Verification/device-tests.md)。

## 开发

用 Xcode 27.3 打开 `Popdo.xcodeproj`，选 `Popdo` 运行；默认用本机临时签名，不需要开发者账号。命令行：

```bash
xcodebuild -scheme Popdo -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath build/release build
```

应用在 `build/release/Build/Products/Release/Popdo.app`。测试按功能跑，`--filter` 后写测试目标：

```bash
swift test --package-path Packages/Toolkit --filter '^ContractsTests\.'
```

截图、选区、快捷键等目标会弹窗、抢键盘，跑的时候不要用电脑。

| 目录 | 内容 |
|---|---|
| `App/` | 应用外壳：菜单栏、搜索面板、设置，把各插件装配起来 |
| `Packages/Toolkit/` | 契约、服务、共用外观和全部插件，以及它们的测试 |
| `AppTests/` | 装配后的应用测试 |
| `Config/` | 版本号、签名与构建设置 |
| `specs/` | 每个功能的规格与任务卡 |
| `docs/` | [文档入口](docs/README.md) |

## 翻译服务的出处

谷歌翻译由 Google Translate 提供，接口是 [Cloud Translation](https://cloud.google.com/translate)。要用自己的密钥，每月免费 50 万字符，超出会扣费。译文由机器生成，谷歌的免责声明在它的服务表单里。
