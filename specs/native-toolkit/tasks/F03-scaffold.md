# F03 目标、占位与登记骨架

归属：框架　　指派：sonnet　　依赖：F01；T05、T11、T13 已合入

照哪些画板：无

另注：T05、T11、T13 里有哪个还没合入，先给它的目标放同名占位，合入时由主会话用它的源文件替换，`Package.swift` 那几行不变。

背景：八个插件同时开工会在 `Package.swift`、`Plugins.swift`、工程设置上互相撞。本卡一次把全部目标、占位源文件、占位登记、插件头和用途说明加好，之后各组只写自己目录里的文件（[框架扩展设计](../design/framework.md)第 6 节）。已核实：库产品里的目标目录为空时 SwiftPM 报错，放一个只有注释的 `.swift` 即可构建。

范围：`Packages/Toolkit/Package.swift`；设计第 6 节目标表里每个目录的 `Placeholder.swift`；`App/Composition/{Plugins,Registration,Composition}.swift` 与各插件的占位登记文件；`App/Shell/Categories.swift`；`App/Shell/AppDelegate.swift`（启动完成时调各登记的 `launch`）；`Config/App.xcconfig`、`Config/App-Info.plist`。只改本卡负责的功能和登记，不改其他插件或组件的内部实现或放宽验收条件。参照[任务索引](README.md)。

需求范围：MOD-06、PLG-06。

完成标准（[功能需求文档](../spec.md) A32）

- [ ] 第一步先验证 `INFOPLIST_FILE = Config/App-Info.plist` 与 `GENERATE_INFOPLIST_FILE = YES` 同时设置时，构建出的属性表既有文件里的键也有 `INFOPLIST_KEY_` 的键；不成立就改用设计第 6 节的退路，并把结果写进报告。
- [ ] 设计第 6 节目标表里的目标、测试目标全部在 `Package.swift`，每个组件一行 `component(…)`；库产品与 `ToolkitTestSupport` 的依赖相应更新；干净构建与 `DependencyTests` 通过。
- [ ] `Plugins.swift` 有九个插件头（次序照设计裁决 22）与全部占位登记，含宿主能力的五个（`App/Composition/Host/{Data,Settings,Dialogs,Permissions,Shortcuts}+Registration.swift`）；应用启动后侧栏、菜单、搜索、快捷键页与本卡之前完全一样（没有组件的插件不出现）。
- [ ] `Registration` 有 `settings`、`beforeEnable`、`maintenance`、`launch`、`pages`、`searchSources` 六个带默认值的字段；设置窗的页面与搜索面板的来源由「固定的几项 + 各登记的 `pages`、`searchSources`」拼成，现有页面与来源的次序不变；`Composition` 把 `shell`、`focus`、提示窗的开法留成登记闭包取得到的属性。
- [ ] 两个跨登记文件的接点：`Composition.serviceDirectory`（默认是从 `External+Registration.swift` 挪过来的 `NoServices`）与 `Composition.liveOccupancy`（默认返回 nil）。外接服务与选区的登记各改一行，改成调用时才读这两个属性；有测试在全部登记执行完之后再换掉它们，断言 `ExternalCenter` 与 `SelectionCenter` 看到的是换过的值。现有另外两个登记不改。
- [ ] `Plugins.plugins(from:_:)` 只列至少有一个非公共组件的插件，有测试。
- [ ] 构建出的属性表里有语音识别的用途说明；`AppTests` 有一条只读属性表的检查。
- [ ] 任取两个占位目标各删掉目录、登记文件和 `Package.swift` 里的行，其余不改即可构建（在临时副本里做，不提交）。
- [ ] 记录干净构建耗时与本卡之前的对比。
- [ ] 本卡测试和宿主构建通过，记录系统版本、开关、权限、真实验证与未测范围。
