# F21 系统服务菜单补上「钉住所选文字」

归属：框架　　指派：opus　　依赖：T26、T17、T09

照哪些画板：BaseServicesMenu

设计见 [translate.md](../design/translate.md)「系统服务」一节：`NSServices` 应有两项，第二项等「钉住」的 `entries` 加上 `.service` 后再登记。现在已经加上，菜单里却仍只有「翻译所选文字」。

## 做什么

- `App/SelectedTextService/SelectedTextService.swift` 加 `pinSelection(_:userData:error:)`，走同一个 `handle`，动作编号写死为贴图的「钉住」。
- `Config/App-Info.plist` 的 `NSServices` 加第二项「钉住所选文字」→ `pinSelection`，其余键与第一项一致。
- 不改契约、不改贴图与翻译的代码。贴图没开时只给开启提示，不读所选文字。

## 完成标准

- [ ] 贴图开着：交来的文字钉成一张文字贴图，只读一次专用粘贴板，不碰通用剪贴板。
- [ ] 贴图关着：一次都不读，提示「贴图未开启」和「去开启」。
- [ ] 空白文字什么也不做；`userData` 与文字内容不影响选哪个动作。
- [ ] 测试核对 Info.plist 里的每个 `NSMessage` 都有对应方法，漏一边就失败。
- [ ] 真的服务菜单（要登记到系统）不测，写进报告「没真机验证的」。
