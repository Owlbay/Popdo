# T01 把「边收边核对」提出来共用

指派：opus　　依赖：无

背景：更新的压缩包和公式权重都要「收到文件里、边收边算、大小与 SHA-256 不对就不要」。这一段现在是 `Updater.fetch` 的私有代码。

范围：

- 新增 `Packages/Toolkit/Sources/Services/Updates/CheckedDownload.swift`，公开；`Updater.swift` 改用它。
- `Packages/Toolkit/Tests/UpdatesTests/` 只加不改。
- 不许碰：`UpdateTransport.swift` 的主机名单、跳转与请求头；清单、验签、解压；`App/`。
- 接口能被模型那边直接用：给地址、放到哪、应有的字节数与 SHA-256、进度；网络出口由参数给。

完成标准：

- [ ] `make test T=UpdatesTests` 通过，原有测试一条不改
- [ ] 新测试覆盖：内容不对、超长、偏短时抛错；进度不重复、不倒退
- [ ] `make check` 通过
