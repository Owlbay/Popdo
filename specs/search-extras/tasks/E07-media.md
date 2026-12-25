# E07 图片、视频接着做

指派：opus　　依赖：T11、E06

背景：搜到图片只能打开。「编辑」「识字」已经能收文件，长截图结果也是这样交出去的，只差接上。

范围：

- 要改：`Plugins/Search/Files/FileActions.swift`（T11 新建）、`Plugins/Search/Files/FilesComponent.swift` 的清单加可选能力 `imageFiles`；`SearchFilesTests`、`SearchFlowTests`、`AppTests/SearchPluginTests.swift`。
- 不许碰：`Capture`、`OCR`、`Record`、`Core/Contracts`。
- 可参照：`Capture/Scroll/LongResult.swift`、剪贴板历史交出图片的写法。
- 画板：SearchImage。

要点：

- 用现有的 `FileType.of` 认图片、影片，再用 `ActionHandoff.actions(at: .resultPanel, for:)` 分别问 `.image`、`.video`。直接问 `.file` 会把两边的动作混在一起。
- 动作能收 `.file` 或 `.video` 就交文件，授权填 `searchResult`；只收 `.image` 的先用 `ImageFiles.load` 读出来再交，交完、失败都要放掉。
- 名称取 `entryTitles[.resultPanel]`，没有就用标题。放在「预览」后面自成一组。
- 只列文件，不列文件夹、云端没下载的、照片图库这类包。
- 执行前走同一个复核。与「打开」一样，复核通过就收面板，然后才做；读图读不出来，由现有的失败提示窗写原因。不为它改面板。
- 「动图」默认没开启，那时不列「转成动图」，也不在搜索里写死它。测试里先开启。
- 「编辑」收到的文件名要带过去，窗口标题写的是它。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(SearchFilesTests|SearchFlowTests|ContractsTests)\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/搜索接进应用` 通过
- [ ] 功能关着时那一项不在；复核不通过时交接替身没被叫到
- [ ] 图片读不出来：提示窗写了原因，交接替身没被叫到
- [ ] 只收图片的动作，收到的是图片数据；取消时图片已放掉
