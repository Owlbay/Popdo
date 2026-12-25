# T22 产品名改 Popdo，拆开拼接的文字

指派：opus　　依赖：T11、T15、T21；与补充规格 E05 同时做时，`SearchModel.swift` 只动下面点名的两处

背景：用户 2026-12-25 定产品名中英文都是 Popdo；多语言已定稿，它的规格第 10 节点了搜索里两处会挡住翻译的写法，趁没合入先改。

范围：

- 要改：
  - `Config/App-Info.plist` 服务菜单「在「一下」里搜索」改成「在 Popdo 里搜索」，连同 `AppTests/SelectedTextServiceTests.swift`；本分支新写的注释里的「一下」；本规格与补充规格正文里当产品名用的「一下」。
  - `App/Shell/Search/SearchModel.swift` 的 `StatusButton`：中文不作 `rawValue`，用代号加 `title`。
  - 同一文件里从动作标题截掉「到…」「…」再拼「正在…」的一处：由动作自己给出整句，如「正在移动」「正在复制」「正在移到废纸篓」。没给的写一句不带动作名的「正在处理」。
  - 需要契约字段时，只在 `SearchResult.Action` 加一个可选的、有默认值的。给出整句的是 `Plugins/Search/Files/FileActions.swift` 与 `Plugins/Search/Apps/AppsComponent.swift` 里会显示它的那几个。
- 不许碰：「按一下」「点一下」这类不是产品名的；别的分支原有文字；`E05` 要改的筛选、`controls`。

要点：

- 中文界面除产品名外逐字不变：现在显示什么，改完还显示什么，先列出现有各动作的「正在…」再对照。
- 新写的文字守多语言第 10 节的八条。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(SearchFilesTests|SearchAppsTests|SearchFlowTests|ContractsTests)\.'` 通过（含「产品名不写一下」的用词检查）
- [ ] `apptest.sh <目录> -only-testing:AppTests/系统选词 -only-testing:AppTests/访达交来的文件夹 -only-testing:AppTests/搜索面板的动作 -only-testing:AppTests/搜索规则` 通过
- [ ] 把动作标题换成别的字，底栏「正在…」不受影响；撤销与取消按钮照常
