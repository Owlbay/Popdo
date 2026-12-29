# T02 拖放架组件：内容、规则与临时文件

指派：opus　　依赖：T01

背景：架子除界面以外的全部：收图、编码、上限、展开与收起的状态、临时文件、清理。做完后新目标能编译、能测，但没有登记进应用，也没有窗口，用户看不到变化。对应 spec 第 2、4（临时文件）、5、6、8 节。

范围：
- 要改：新建 `Packages/Toolkit/Sources/Plugins/Capture/Shelf/`（组件、清单、内容清单、临时文件、偏好、翻译表）；`Packages/Toolkit/Package.swift`（产品列表、`component("CaptureShelf", path: "Capture/Shelf", services: ["Look"])`、测试目标 `ShelfOffscreenTests`）；新建 `Tests/ShelfOffscreenTests/`。
- 不许碰：`Plugins/Capture/` 下别的组件、`App/`、`Core/`。
- 可参照：`PinComponent`（幕布、锁屏、换屏、只在有内容时监听、`holdings`、`shutdown`）、`PinEnvironment`（屏幕与指针可替换）、`ScrollComponent`（数据目录、`storedData`）、`specs/native-toolkit/design/record.md` 里缓存目录的约定。

要点：
- 界面留一个接口给 T03、T06：组件只告诉「展示者」现在有哪些图、是展开还是收起、在哪块屏；本卡用一个什么都不画的展示者，测试用记录调用的替身。样式与展示者的对应由偏好决定，本卡里三种样式都先落到那个空展示者上。
- 图到手后先出缩略图，再后台编码成 PNG、放掉像素；一次编码一张。编码完成前就退出或被移除，要取消并放掉。
- 自动与主动上架按 `call.source` 区分（spec 第 2 节）：是否展开、失败是否抛错、过大怎么办都不同。
- 时钟、屏幕、指针、数据目录都从环境里取，测试里替换。
- 等着删的临时文件只用一个延时任务；`sweep` 与 `wantsResume` 的条件见 spec「临时文件」。
- `unsaved` 不实现（保持为空）。账本：`shutdown` 返回后本组件为零。
- 清单里的 `captured`、`resultPanel` 等入口照 spec 第 8 节的表写全；固定键（作用域 `shelf`）留给 T03。

测试约束：全部离屏；不创建会显示的窗口，不写系统剪贴板（用替身），临时目录用 `FakeDataFolder`。只跑 `ShelfOffscreenTests`，以及因为改了 `Package.swift` 要看一眼的依赖检查所在的 `ContractsTests`。

完成标准：
- [ ] `swift build --package-path Packages/Toolkit` 成功
- [ ] `swift test --package-path Packages/Toolkit --filter '^(ContractsTests|ShelfOffscreenTests)\.'` 通过
- [ ] spec 验收标准里这几条各有用例：自动与主动上架的差别、同一资源去重、20 张与 128 MiB 上限、单张过大、幕布、锁屏、屏断开、移除 10 分钟后删文件、`shutdown` 后目录空且账本为零、没有图时没有任何监听与任务、`unsaved` 为空、`holdings`
