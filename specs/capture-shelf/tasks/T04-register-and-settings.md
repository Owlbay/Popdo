# T04 登记进应用，加设置区

指派：sonnet　　依赖：T03

背景：把组件接进应用。做完后用户能在「设置 › 截图」里打开「拖放架」，从选区工具栏、编辑窗口、贴图菜单「放上拖放架」，再拖出去；截图后自动上架要等 T05。对应 spec 第 8 节的偏好表。

范围：
- 要改：新建 `App/Composition/Capture/Shelf+Registration.swift`；`App/Composition/Plugins.swift`（`registrations` 里 `.pin` 之后加一项）；`Plugins/Capture/Shelf/` 里新建设置视图；`AppTests/DeliveryTests.swift` 的清单；`scripts/stage-reports/combos.json`；翻译表（`scripts/languages/sync.sh CaptureShelf`）。
- 不许碰：别的组件的登记文件、`Popdo.xcodeproj`（`App/` 是自动收录的目录，不用改工程文件）、`App/Onboarding/Purpose.swift`（默认关，不进推荐组合）。
- 可参照：`App/Composition/Mouse/MouseScroll+Registration.swift`（带设置区的登记）、`MouseScrollSettingsView`（用 `SettingsContext` 读写偏好）、`Pin+Registration.swift`。

要点：
- 设置区用 `.afterActions`。本卡只列已经做好的样式：卡片、把手；「晾衣绳」与「指针停在屏幕顶边时显示」由 T06 加。
- 「位置」只在卡片、把手时显示。改了立即对活着的架子生效；组件关着时也能改，不创建实例。
- 数据目录、偏好、系统事件、幕布、剪贴板、图片文件、交接都是宿主已有的能力，不需要新登记服务。
- 默认关：`combos.json` 与交付清单里都写 `off`。

测试约束：设置视图用 `Offscreen` 测。`AppTests` 跑在应用进程里，会出菜单栏图标，只在用户离开电脑时跑，而且只跑「交付清单」一组。

完成标准：
- [ ] `swift test --package-path Packages/Toolkit --filter '^(ReleaseMatrix|ShelfOffscreenTests)\.'` 通过
- [ ] `xcodebuild -scheme Popdo -destination 'platform=macOS,arch=arm64' build` 成功
- [ ] 用户离开时：`xcodebuild -scheme Popdo -destination 'platform=macOS,arch=arm64' test -only-testing:AppTests/交付清单` 通过；没跑就在汇报里写明没跑
- [ ] 新用例：设置视图在两种样式下显示的行正确；改偏好后读回一致
