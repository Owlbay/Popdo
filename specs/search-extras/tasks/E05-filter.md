# E05 筛选按钮

指派：opus　　依赖：E01、E03、E04

背景：种类、时间、大小只能手打，没有一处告诉用户能这样写。

范围：

- 要改：`Plugins/Search/Files/FileSource.swift` 的 `controls`；`App/Shell/Search/{SearchModel,SearchPanel,SearchView}.swift`；`App/Shell/HostComponent.swift` 加 ⌘F；对应测试。
- 不许碰：`Core/Contracts`、`FileQuery` 的解析。
- 可参照：动作层的分层、上下选与 Esc。
- 画板：SearchFilter、SearchExtraStates 的「筛选」「筛选 · 大小」。

要点：

- 照规格第 3 节。选一项就是把标签加进现在的输入行：文字、位置、别的标签都留着，类别不变。
- 动作仍用 `.rewrite`，改的是 `SearchModel.rewrite` 的规则，以 T19 改后的为底：文字没变、位置没变，只有 `isFilter` 的标签不同时，类别不动，也不记成可用 Esc 返回的一层；其余照旧。
- 「清除筛选」走同一条规则：只去掉了筛选就留在原类别，连文件夹线索一起去掉的才回「全部」。
- 同一项只留一个：选「影片」替掉「图片」，再点「影片」去掉。手打的并列标签在菜单里都画勾，选别的就全部替掉。
- 正在浏览时，条件只在这个文件夹里生效。「只看这一层」还在。
- 系统搜索关着不列「正文」。正文开着时，右侧仍有实心的「正文」开关，一眼看得出多查了正文。
- ⌘F 只在按钮出现时有效；登记成固定按键，免得被绑成全局键。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(SearchFilesTests|SearchFlowTests|ContractsTests)\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/搜索规则 -only-testing:AppTests/搜索面板的按键 -only-testing:AppTests/固定按键` 通过
- [ ] 菜单里每一项各有一条测试，与手打写法得到同样的标签；「最近 7 天」对的是 `改于:最近7天`
- [ ] 在「文件」里选筛选、换一个、去掉、点「清除筛选」，都还在「文件」；Esc 不会退回选筛选之前
- [ ] 从打开到选好，只用键盘走完有一条
