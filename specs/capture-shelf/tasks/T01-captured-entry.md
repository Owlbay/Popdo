# T01 契约与路由：「截图收场」入口

指派：sonnet　　依赖：无（`specs/pin-editing` 的 T01 也在改同两行，等它合入后再动手）

背景：让截图、编辑、长截图在复制或保存成功后能喊一声「有谁要这张图」，而不认得答应的是谁。做完后入口可用，但还没有人喊、也没有人接，界面没有变化。对应 spec 第 2、8 节。

范围：
- 要改：`Packages/Toolkit/Sources/Core/Contracts/Identifiers.swift`（`EntryID.captured`，加入 `reserved`）、`Core/CommandRouting/CommandRouter.swift`（`handoffEntries`）、`Core/Contracts/` 下新建一个文件放 `ActionHandoff` 的扩展；测试放 `ContractsTests`、`CommandRoutingTests`。
- 不许碰：`Plugins/` 下任何文件、`HostServices.swift` 里已有的签名、`contractVersion`。
- 可参照：`pinInline` 入口是怎么加的（`specs/pin-editing/spec.md`「接口」）；`CommandRouter.Handoff.perform` 里「调用方不等对方」的写法。

要点：
- 扩展做一件事：取 `captured` 入口上接受图片的动作，逐个 `perform`，每个各带一份记在发起方名下、交出去就不再管的图片引用；不等返回。任何一个抛错只丢弃它那份引用，不影响别的，也不往外抛。
- 发起方随后可能立刻释放自己的图、关掉窗口甚至被停用，扩展不能因此崩或漏放引用。
- `Identifiers.swift` 与 `handoffEntries` 只在行尾追加，不重排，减少与 `pinInline` 的冲突。

测试约束：只用替身（`RouterBench`、`FakeHostComponent`），不开窗口。只跑下面两个目标。

完成标准：
- [ ] `swift test --package-path Packages/Toolkit --filter '^(ContractsTests|CommandRoutingTests)\.'` 通过
- [ ] 新用例：以 `captured` 取得动作并发起；没有接收方时什么都不发生；接收方挂起不返回时扩展立即返回；接收方抛错时账本上不留图片
