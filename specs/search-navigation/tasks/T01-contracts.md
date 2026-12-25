# T01 契约

指派：opus　　依赖：无

背景：面板、索引与文件、宿主能力三条线要同时开工，先把它们之间的话定下来。

范围：

- 要改：`Core/Contracts/SearchSource.swift`、`Hosting.swift`（`liftSearch` 带位置的版本）、`Content.swift`（只加 `FileRef.Grant.searchResult`），新文件 `Core/Contracts/FileWork.swift`；对应的 `ContractsTests`；`CommandRouting/CommandRouter.swift` 只把带位置的 `liftSearch` 转给来源。`App/Shell/Search/SearchPanel.swift` 里对 `Effect` 的 `switch` 补最小的分支，行为留给 T05。
- 不许碰：任何来源与插件的代码。
- 可参照：`Core/Contracts/HostPlaces.swift` 里能力的写法。

要点：

- 照规格第 9 节。全部新增都有默认值，现有来源一行不改就能编译。
- `trail` 是 `nil` 还是空，意思不同：`nil` 不是位置标签，空的是最外层。写进注释。
- 判断是不是同一处只用 `isSamePlace(as:)`。现有标签的编号每次随机，用 `==` 永远不等。
- 面板不认识目录：进入、回上一级只靠 `enter` 与 `trail`。

完成标准：

- [ ] `pkgtest.sh <目录> --filter '^ContractsTests\.'` 通过，含「两次分别造出的同一处判为同一处」
- [ ] `apptest.sh <目录> -only-testing:AppTests/组件的搜索来源` 通过
- [ ] `git diff --stat` 里没有 `Plugins/`
