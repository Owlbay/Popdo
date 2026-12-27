# T08 索引照规则略过

指派：opus　　依赖：T07

背景：真正省下空间的一张卡。要做到老索引平滑升级，且怎么改都不丢用户的文件。

范围：

- 要改：`Plugins/Search/Index/{Schema,IndexStore,DirectoryIndex,IndexReader,FileTree}.swift`，`Common/FileIndex.swift`；`Index/Settings/FoldersModel.swift` 只把 `locate` 与判重挪到 `Index/Volumes.swift` 并改调用处。
- 系统搜索一路：`Files/Merge.swift` 的过滤；`Files/Spotlight.swift`、`SystemSpotlight.swift` 给 `FileDisk` 加「读普通文件开头几个字节」与「列一层的名称」，后一个只在命中后要排除的写法带 `*` 时才调；`Files/FilesComponent.swift` 与 `FileSource.swift` 只改造过滤器的那一行。
- 测试：`SearchIndexTests`、`SearchFilesTests`、`SearchFlowTests`（含两处 `FileDisk` 替身）。
- 不许碰：设置界面的画面、面板、查询语法、`Core/Contracts`。

要点：照规格第 5 节「数据」以下各条。容易做错的：

- `skipped` 表只在打开库的准备步骤里建，不写进建表清单：新库会先走准备步骤，两处都建会冲突。
- `place` 现在看到外层已有这一行就直接返回。那一行若是略过的，要改回普通、分成自己的一棵树、深核对，否则显示 0 项且永远不扫。
- 清空一个文件夹之前，先把里面单独添加过的目录分出去，写法照现有的移除目录一段。
- 清 `skipped` 的地方有四处：进暂存、重建收尾直接改 `tree` 的那句、清空暂存、被认领。
- 标志文件的事件：「旁边」的让它所在的那一层入队，并把这一层里名称对得上、规则又要看「里面」的下级各自入队（`target`、`vendor`、`Pods` 这类，上一级答不了）；「里面」的让受影响的文件夹自己和它的上一级都入队，不先看它是否已被略过。只让上一级入队不行：上一级是浅核对，不会去问还没标记的下级。`.git` 与 `insideAbsent` 里写的也算标志。
- 整个文件夹移进来时只有它自己的事件，所以事件路径等于标志的开头几段也算，例如 `conda-meta`。
- 事件路径里判出某一段该略过、而库里还没有标记时，把那个文件夹自己入队，不能只丢掉。
- 移除单独添加的目录时，它自己与上一级都重判。
- 每个已添加目录「自己是不是缓存文件夹」记在 `meta`。对账时、收到它自己的标志事件时、开关规则组时重算，变了就深核对这个目录。它旁边的文件不在监听范围里，靠下次对账补上。
- 系统搜索那一路按文件夹缓存标志，每次查询一份。
- 读开头几个字节只读普通文件，不跟随链接，云端没下载的不读。
- `FileIndex` 新增：略过了多少（按组）；名称命中了哪些略过的文件夹；某处是不是被略过；把一个文件夹认成目录记录（`locate`，与添加目录的表单共用一段，在后台做）。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^(SearchCommonTests|SearchIndexTests|SearchFilesTests|SearchFlowTests)\.'` 通过
- [ ] 同一棵树走扫描、监听、系统搜索三条路，结论一致
- [ ] 标志：里面出现、里面消失、两段路径、整个文件夹移入，各一条；`dist` 旁边出现 `package.json`、关掉那一组，各一条；略过后里面再出现 `.git` 会放开
- [ ] 单独添加一个 `target`：里面的 `build`、`DerivedData` 在三条路上都收
- [ ] 内容在前、旁边的标志在后：先有 `target` 后建 `Cargo.toml`，先有 `vendor/modules.txt` 后建 `go.mod`，都会略过
- [ ] 单独添加的 `build` 里后来出现 `CMakeCache.txt`，更深的 `DerivedData` 变为搜得到；标志消失后恢复略过
- [ ] 加一条用 `SEARCH_REPO` 打开的测试，命令与期望照规格验收标准
- [ ] 现有的随机改动对照测试加入标志文件增删、规则开关与单独添加内层；每轮核对 `skipped` 每一行都有 `tree > 0` 且 `kind = 3` 的行
- [ ] 测试夹具里存一份旧版索引库：升级后原有行编号不变，期间查得到
- [ ] 报告写出：本仓库扫描前后的条目数与库大小；`SEARCH_SCALE=100000` 的 P95；编译时监听一路的处理器占用
