# E08 固定应用、文件夹、文件

指派：opus　　依赖：E03、E05、E07、E12、T13

背景：现在只有命令能固定。常用的只能等 T13 慢慢排上来，不能自己定。

范围：

- 要改：`Plugins/Search/Apps/{AppsSettings,AppCatalog,AppsComponent}.swift`、`Plugins/Search/Common/FilesSettings.swift`、`Plugins/Search/Files/{FileActions,FileSource,FileRows,FilesComponent,Merge}.swift`；`Plugins/Search/Index/Volumes.swift` 原样挪到 `Plugins/Search/Common/Volumes.swift` 并公开；`Plugins/Search/Files/{Spotlight,SystemSpotlight}.swift` 只给 `FileDisk` 加两个方法；`App/Shell/Search/{SearchModel,SearchView}.swift` 只改空输入时的分组；对应测试。
- 不许碰：`App/FavoriteCommands`、`Index` 的其他文件、`Core/Contracts`。
- 可参照：命令的「固定」（`CommandSource.pin`）与它的图标。
- 画板：SearchPinned、SearchExtraStates 的「固定多于 4 个」。

要点：

- 照规格第 2 节。应用来源也填 `answersBlank`，只看偏好，不等应用清单。
- 固定的行填 `pinnedAt`。空输入时面板把它们归成「固定」一组，照时间排，默认选中第一个；没有固定的就不画标题，与现在一样。
- 只画 4 行，多的收成「全部固定　9」，与现有的「全部文件」同一种行；执行它就地展开，收起面板后恢复。
- 「固定」一组里不画图钉，查找时在别的组里才画；两处旁白都念「已固定」。
- 刚打开时：名称与副标题用存下的；应用的图标照旧加载，文件夹与文件用通用图标，不向那个路径要。
- **找回位置**：`FileDisk` 加两个方法，一个答某个路径在哪个卷的什么位置，一个答某个卷的某个位置现在的路径；后一个是空的，就是盘没插。用挪过来的 `SystemVolumes` 实现，都在 `DiskLane` 上调用。不经过 `FileIndex`，没有登记独立索引时也能固定。
- 执行前先找回位置再复核，动作用找回来的路径，不用存下的那个；路径变了就把新的存回去。进入文件夹读到「不在了」时，也照这个办法再找一次。复核只看还在不在、种类对不对，不比文件号。
- Popdo 里改名、移动了固定的文件或文件夹，记录跟着改；撤销也跟着回去。别名（E10）用同一处。
- 同一级别里次序是：固定的、常用的（T13）、其余。
- 满 8 个再固定，不顶掉别的，底栏写「先取消固定一个」。
- 关掉应用搜索或文件搜索，对应的固定项不列，记录留着。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(SearchAppsTests|SearchFilesTests|SearchFlowTests|SearchIndexTests|ContractsTests)\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/搜索规则 -only-testing:AppTests/搜索分组 -only-testing:AppTests/组件的搜索来源 -only-testing:AppTests/搜索接进应用` 通过
- [ ] 盘换了挂载点仍打得开；盘没插写「磁盘未连接」；没有登记独立索引时固定照样能用
- [ ] 固定 9 个时只画 4 行加一行「全部固定」，命令露得出来；有选目录卡又有固定的，默认选中第一个固定的
- [ ] SearchPinned 与真窗口截图对照过，浅色深色各一次
- [ ] 旧偏好读得出来，新偏好里的固定项缺字段时只丢那一条
- [ ] 空输入时读盘替身与图标加载都没碰过固定的文件；16 个固定项时第一帧不慢过 16 ms
