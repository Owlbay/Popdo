# T01 找到网盘，列进选目录卡

指派：opus　　依赖：无

背景：现成的位置（个人文件夹、iCloud 云盘、网盘、外接盘）要有一份共用的规则。这张卡写下它，并先用在面板上：选目录卡、没有结果时的「没查：…」。

范围：

- 要改：`Packages/Toolkit/Sources/Plugins/Search/Common`（共用的规则：网盘在哪、哪些名称算、次序）；`Files/FilesComponent.swift` 的 `askPlaces`、`picks`、`setup`；`Files/FileSource.swift` 的 `unsearched`；`App/Resources/InfoPlist.xcstrings` 与 `Config/App.xcconfig` 加 `NSFileProviderDomainUsageDescription`；对应测试，含 `AppTests/SearchPluginTests.swift` 里核对用途文字的那一条。
- 不许碰：`Index/`、`Core/Contracts`、`FileSource.swift` 的 `spots`（决策 9）、`FolderWalk` 的 `guarded`。
- 参照：iCloud 云盘怎样问、怎样晚到再补（`hasCloud`、`ask("cloud", …)`）；授权用途照 `NSRemovableVolumesUsageDescription` 的两处写法；测试照 `SetupTests.swift`、`NotSearchedTests.swift`。

要点：

- 规格第 1、2、4、6 节。只读一层的名称，用 `FileDisk.names(in:)`，不能用会逐项看属性的 `list`。
- 共用的规则不碰磁盘：给它各处答回来的名称，它给出位置。磁盘由各自模块问，T02 才能用自己的方式接。
- 点「开始」后先让系统问完再一起加，现有的 `add` 已经这样做，网盘跟着走，不另写。

完成标准：

- [ ] `swift test --package-path Packages/Toolkit --filter '^(SearchCommonTests|SearchFilesTests|ContractsTests)\.'` 通过
- [ ] 有测试：两个网盘的次序与默认不勾；`.DS_Store` 这类不算；没有、空的、读不了时与现在一样；停住不答时先出别的
- [ ] 有测试：点「开始」前没有打开、查看任何一个网盘；点了以后只打开勾了的
- [ ] 有测试：「没查」里有没加的网盘，加了就没有；关掉「隐藏文件夹」规则又加了个人文件夹时不算没查
- [ ] 应用测试 `-only-testing:AppTests/搜索接进应用` `-only-testing:AppTests/名称与图标` 通过
- [ ] 构建后 `plutil -p` 看得到新的用途，中英文各一份
