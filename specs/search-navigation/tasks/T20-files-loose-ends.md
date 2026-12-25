# T20 文件来源：补上没接通的几处

指派：opus　　依赖：T10、T19

背景：核对时发现下面几处与规格不符，都是已经做完的卡漏下的。

范围：

- 要改：`Plugins/Search/Files/{FilesComponent,FileSource,FileRows,FolderListing,SystemSpotlight,Merge}.swift`、`Plugins/Search/Common/{FileIndex,ExcludeRule}.swift`、`Plugins/Search/Index/IndexReader.swift`；`App/Shell/Search/SearchModel.swift` 只改「哪些类别可选」；对应测试。
- 不许碰：`Core/Contracts`、`Apps`、索引库的表与版本号。`FilesComponent.swift` 里拼动作的一段由 T11 在改，这张卡不动它。

要点：

- 在文件夹里选「应用」要列出这一层与更深处的 `.app`，并给条数。不在文件夹里时，文件来源对「应用」答空，不影响应用来源的条数。
- 带着某个标签时，所有来源都答不了的类别不列出来；当前正选着的那一类变得答不了时，回到「全部」。
- 链接指向文件夹的，能进入、归「文件夹」；指向应用的归「应用」。看链接在 `DiskLane` 上做，不拖住界面；断掉的链接归「文件」，不报错。`/Applications/Safari.app` 就是链接。
- 要找的词正好是被「不查找」按名称挡下的文件夹（`node_modules`、`.build`、`.git`），且没有别的文件夹命中时，写「「不查找」略过了 N 个叫「…」的文件夹」，给「列出来」与「看不查找的规则」。说法与内置规则那一条一致。索引里没有这类行时只能靠系统搜索那一路，数不准就写成「N 个以上」，不为它改库。
- 只看一类而名额用满时，底栏写「只列出前 200 项，再多写几个字」。
- 面板里的选目录卡补上「会收录 Spotlight 里排除的位置」，与设置里的表单说法一致，画板 `BaseSearchFirst` 一起改。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(SearchCommonTests|SearchFilesTests|SearchIndexTests|SearchFlowTests|ContractsTests)\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/搜索规则 -only-testing:AppTests/搜索接进应用` 通过
- [ ] 每条要点各有一条测试，链接一条用真的临时目录与链接
