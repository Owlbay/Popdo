# U06 搜索面板

指派：opus　　依赖：U03、U04

背景：搜索面板现在是固定 680 × 420，常驻预览栏和底栏。改成高度随内容变、没内容的栏不画，并把后面几张卡（应用、文件、拖入）要用的行结构先留好。

## 范围

要改的文件：`App/Shell/Search/SearchPanel.swift`、`SearchView.swift`、`SearchModel.swift`、`CommandSource.swift`；`AppTests/SearchTests.swift`。

不许碰：`CommandSearch` 的匹配规则（`AppTests/SearchTests.swift:7` 套件「搜索规则」原样通过）；`App/Shell/StatusMenu.swift`、`HostComponent.swift`；`Packages/`。不为还没有的来源写任何代码。

可参照：现有的面板定位 `SearchPanel.swift` 的 `place()`；行的画法 `SearchView.swift:140` 附近。

## 照哪些画板

Search、BaseSearchEmpty、BaseSearchEmptyDark、BaseSearchNone、BaseSearchBusy、BaseSearchFail、BaseSearchActions、BaseSearchActionsDark。

## 要点

- 全部尺寸与规则见规格「9 搜索面板」。
- 高度：面板按行数自己算，顶边不动，内容区上限 368 点，无动画；换词后等第一批结果到了再改高。`SearchPanel.swift:39` 现在是 `sizingOptions = []`，保持由面板定高，不靠内容反推。
- 输入框在重排时不能被移出再放回（会丢焦点和输入法正在组的词）。
- `SearchItem`（`SearchModel.swift`）要能表达：单行或双行、行尾附件、不可执行但可选中、是否有预览。命令来源都用默认值。
- 命令行：不写归属；「也叫」移进旁白；来源只在重名时写进行内。`CommandSource.swift:22-23` 的 details 相应调整。
- 底栏、⌘K 浮层、没有结果、来源失败提示条的样子与原文见规格。
- 「功能未开启」行只留结构，不接入。
- 失去键盘就收起（`SearchPanel.swift:75`）保留，但写成面板的一个可改开关，方便 T09。

## 要改的现有测试

`AppTests/SearchTests.swift` 套件「搜索面板」：`:113` `只用键盘_唤起_筛选_执行退出`（旁白名）；`:127` `方向键移动_CmdK展开_Esc逐层返回`（⌘K 后列表不变）；`:141`、`:150`；`:165` `零命中可清除_失去焦点即收起`。新增用例见规格 B10。

## 完成标准

- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过，「搜索规则」套件一条未改。
- [ ] `cd Packages/Toolkit && swift test` 全部通过。
