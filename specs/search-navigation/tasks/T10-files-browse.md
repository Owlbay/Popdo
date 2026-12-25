# T10 文件来源：分类与浏览

指派：opus　　依赖：T05、T09

背景：让文件来源答出「这一层有什么」，把文件夹与文件分开报，并把找不到的原因讲清楚。

范围：

- 要改：`Plugins/Search/Files/{FileSource,FileRows,FilesComponent,Merge,Spotlight,SystemSpotlight}.swift`，新文件 `Files/FolderListing.swift`；`Common/FilesSettings.swift` 只加可选字段（按时间排的文件夹、只看这一层、不再提示选目录）；`Common/FileIndex.swift` 与 `Index/IndexReader.swift` 只给 `FileHit` 补「云端没下载」与设备号，索引、系统搜索、现读三路各自填上；`Files/Settings/ExcludeSection.swift` 与 `FilesReveal` 只加「不查找」的跳转锚点；`App/Composition/Search/Files+Registration.swift`；`Config/App.xcconfig`；测试 `SearchFilesTests`、`SearchFlowTests`、`AppTests/SearchPluginTests.swift`。
- 不许碰：面板、`Core/Contracts`、查询语法。动作只加 `enter`，其余归 T11。

要点：

- 照规格第 2 节的「这一层与下级」、第 5 节的「略过之后」、第 6 节的表；第 1 节里「文件夹」「文件」两类的空输入也归这张卡（最近打开的留给 T13）。
- 每批填 `counts`；更深的行标 `isDeeper`。
- **把新筛选接上**：T09 的种类、日期、大小要填进系统搜索的条件；现在只认词与后缀的几处判断（太短、只有目录、清除筛选）改成「有任何筛选就算有条件」；限定目录与「换个目录…」时留下全部筛选标签。
- 「只在这里搜索」改写绝对路径，连同 `FilesTests` 里写着 `at:<编号>/` 的几处断言。
- **接上带位置的提标签**：`FilesComponent` 实现 T01 新增的那个版本，转给 T09 写好的 `FileQuery`；旧的等于位置为空。漏了也能编译、测试也过，但逐字打的路径走不进去。
- 几路按路径合并时，设备号与文件号当成一对：已有完整一对的不被盖掉，缺的整对补上，「云端没下载」也保留。
- **先换成真实路径**：在后台打开那个文件夹取真实路径（改正大小写、解开链接；磁盘上没有这个名称时，再按 `FolderNames.home` 把显示名换成真名），用 `SearchBatch.place` 告诉面板；再看它在不在某个已添加目录里，在就去问索引。不做这一步，大小写不对时索引与系统搜索的结果会全被滤掉。
- **现读不占公用线程**：放在专用的队列上，同一文件夹同时只读一次，换词共用。查询、收起、停用只等「结果或取消」，不等系统调用返回。
- 每一行都给 `verify`、`dragFile`、`isRemote`、`category`。`verify` 用现有的复核，动作里原来那次去掉；`FileFacts` 加设备号与文件号，系统搜索来的命中第一次列出时就记下，复核一律比它。
- 换批时已经列出的不消失：这一层先到，更深的随后到。
- 首次选目录：勾选项用 `options`，用 T08 的 `locate` 得到目录记录。文字写明只记文件名、会略过什么。点「开始」之前什么也不扫（FIL-01）。
- 目录在扫描、且当前查询查得到它时，自己重问并推新的一批，至多每秒一次；扫完再推一次。面板收起就停。
- 列之前先看是不是还在云端，是就不列。
- 给桌面、文稿、下载、外置磁盘、网络磁盘各写一句用途说明：「列出你打开的文件夹里有什么，不上传。」

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(SearchCommonTests|SearchIndexTests|SearchFilesTests|SearchFlowTests|ContractsTests)\.'` 通过
- [ ] `apptest.sh <目录> -only-testing:AppTests/搜索接进应用` 通过
- [ ] 第 6 节表里除「应用」一行外，每行各有一条测试；只写筛选不写词，全局与文件夹里各一例；旧偏好仍能解出目录清单
- [ ] 在 `AppTests/SearchPluginTests.swift` 里经面板逐字输入 `~/Desktop/报价`，与整段粘贴得到同一个位置与剩余文字
- [ ] 系统搜索先到、索引后到，与现读先到、索引后到，各一例：合并后设备号与文件号都在且正确
- [ ] 真实路径：大小写不同、经过链接、在已添加目录里，各一例
- [ ] 读取永不返回的替身：换词、收起、停用都立即完成
- [ ] 2000 项的本地文件夹从进入到列出不超过 150 毫秒
