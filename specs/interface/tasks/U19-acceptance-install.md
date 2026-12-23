# U19 整体验收、打包并安装

指派：opus　　依赖：U18

背景：最后把规格的验收标准从头跑一遍，逐张对画板，打出发布版，装到 /Applications。安装会退出用户正在用的旧版并把它移到废纸篓，动手前必须得到用户同意。

## 范围

要改的文件：只新建 `specs/interface/reports/` 下的验收记录（该目录已被 `.gitignore` 忽略）。发现的问题不在本卡修：记下来，由主会话退回对应的卡。

不许碰：全部产品代码与测试；`~/Library` 下应用的数据；系统的隐私授权数据库（不用 `tccutil`）。

可参照：native-toolkit 的验收记录 `specs/native-toolkit/reports/`。

## 照哪些画板

规格「13 对照表」里的全部画板，浅色与深色。

## 要点

- 先跑自动的：规格 B01–B22、B28，再做 B29（按新界面重跑 native-toolkit 的 A01、A02、A05、A06、A07、A19、A20、A40 里已交付的部分，逐条记结果和对应的测试名）。
- 打包：`xcodebuild -scheme MacToolkit -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath build/release build`，产物在 `build/release/Build/Products/Release/MacToolkit.app`。先 `codesign --verify --deep --strict` 再往下。
- 安装顺序见规格「1 名称与图标」的「安装与旧版」。退出旧版、把 `/Applications/MacToolkit.app` 移到废纸篓之前，停下来，由主会话把要做的事告诉用户并得到同意；用户不同意就只交付构建产物和安装步骤。
- 移到废纸篓用访达的方式（可还原），不用 `rm`。
- 装好后的人工检查（规格 B23–B27），逐项记结果：
  - 访达、活动监视器、系统设置的录屏列表里显示的名字与图标（「一下」只在菜单栏，`LSUIElement = YES`，不会出现在强制退出窗里，不用去那里找）；`.icon` 在这台系统和 macOS 15 上的样子（没有 macOS 15 的机器就写没测）。
  - 录屏授权是否要重新给；重新给之后首次截图是否正常。
  - 原有的快捷键与功能开关是否还在。
  - 设置窗是否用了新尺寸 820 × 560。
  - 选区工具栏、贴图工具条上的悬停提示是否出得来。
  - 编辑窗口顶栏：拖动、双击、全屏。
  - 贴图的子窗口是否跟着拖动；穿透的四条恢复路径。
  - 每块界面浅色、深色各对一遍画板；允许的差异见规格 B26 列的三类。
- 记录里分三栏：通过、没通过（退回哪张卡）、没测（原因）。

## 要改的现有测试

无。

## 完成标准

- [ ] `cd Packages/Toolkit && swift test` 全部通过。
- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过。
- [ ] 用户同意安装的情况下：`codesign --verify --deep --strict /Applications/一下.app` 无输出，`ls /Applications/MacToolkit.app` 提示不存在（规格 B23）。
- [ ] 验收记录覆盖 B01–B29，每条有结果或没测的原因。
