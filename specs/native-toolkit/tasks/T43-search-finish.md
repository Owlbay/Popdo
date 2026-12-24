# T43 搜索收尾

归属：搜索　　指派：opus　　依赖：T19、T20、T21、F04、F05、F06、F11、F13

照哪些画板：Search、SearchFile、BaseSearchApp、BaseSearchActions、BaseSearchFileActions、BaseSearchBody、BaseSearchBusy、BaseSearchEmpty、BaseSearchFail、BaseSearchNone、BaseSettingsSearch、BaseAlias、BaseAppFolders、BaseFolderAdd、BaseFolderStates、BaseData（目录索引行）、BaseDialogs（清除目录索引）

背景：T19 至 T21 写在框架合入之前，来源、设置与索引都做完了，但没有在正式的面板、路由和设置里走过。这张卡把它们接成一个能用的搜索。

范围：`Plugins/Search/`、`App/Composition/Search/`、相应测试、`design/search.md` 与代码不符的几句。`App/Shell/Search/` 只改接来源时发现的缺陷，逐条写进报告。不改别的插件。

要接的：

1. 正式面板里：命令、应用、文件三类混排的次序，标签与条件，空输入不问应用与文件，边输边出、旧结果不回写，执行时失效的行变灰或撤下。`Tests/SearchFlowTests` 换成真的整链测试。
2. 应用动作用 F13 的分组字段，「设置别名…」前有分隔线。固定按键与面板实际支持的一致。
3. 启动后接着监听已添加的目录；设置里加目录后马上开始扫；设置页打开时再看一眼离线的目录（`.resume` 与 `.settings` 入口）。
4. 「权限与数据」页清除目录索引，走到组件自己的确认框；组件关着时走宿主流程。两条路都要真的清掉，写清为什么两条并存。
5. 设置里的搜索页：各设置区次序、行高、留白与画板一致；「去开启」「搜索范围…」「添加目录…」「设置别名…」都去到对的地方。
6. `SearchAppsTests` 里「原处换成了别的应用_选同一条路径重新关联后又能搜到」一直失败，查清原因并修好，不改松断言。
7. 重复的写法收掉：`DeferralReason` 的短句、键帽底色、条件小标签各留一份。`Look` 的已有文件正由主题团队改，要加就放新文件。
8. `design/search.md` 改成与实际一致（没做的动作、事件号与入库同一个事务、清除的归属、激活改走系统的「打开」）。

需求范围：QCK-01 至 QCK-05、APP-01 至 APP-04、FIL-01 至 FIL-06 中 P0、P1 的部分。

完成标准（[功能需求文档](../spec.md) A03、A34）

- [ ] 上面每一项都有一条不显示窗口的测试，把实现改坏会失败；真面板的键盘与焦点另放一个标 `.ownsScreen` 的小套件。
- [ ] 三个组件任意开关组合：面板、菜单、设置、快捷键页出现和消失都对；关掉后监听、查询、临时文件全部释放，索引按约定保留或清除。
- [ ] 空闲时没有轮询；没有查询时不读目录、不问 Spotlight。
- [ ] 上列画板逐张离屏渲染比对，浅色深色各一遍；差别逐条写进报告。
- [ ] 界面文字过一遍用词扫描，可有可无的话删掉。
- [ ] 真机才能验证的列成一张清单：怎么做、看什么。
