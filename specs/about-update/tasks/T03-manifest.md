# T03 版本比较、清单、验签与挑选

指派：opus　　依赖：无

背景：升级的信任都在这里，只有纯计算，不联网。

范围：新建 `Packages/Toolkit/Sources/Services/Updates` 与 `Tests/UpdatesTests`，在 `Package.swift` 登记。不碰 `ExternalRequests`、`App/`。

做什么：规格第 4 节的版本号、清单解析、Ed25519 验签、从发布列表挑版本。公钥由参数给，可以没有：没有时只比版本号（规格第 5 节末）。测试用现场生成的钥匙，不入库任何私钥。

完成标准：
- [ ] `UpdatesTests` 覆盖验收 A1，以及 A2 中不涉及下载的各项
- [ ] 先验签后解析：给坏签名加坏 JSON，报的是签名不对
- [ ] `ContractsTests` 通过
