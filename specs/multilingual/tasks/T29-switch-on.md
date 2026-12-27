# T29 总开关

指派：opus　　依赖：T30（它等 T09 至 T28；用户 2026-12-26 看过对照页）

背景：这一张提交打开英文，回退它就整个回到只有中文。规格第 9 节。

范围：

- 要改
  - 新建 `App/Resources/InfoPlist.xcstrings`（显示名、麦克风用途、语音识别用途）、`App/Resources/ServicesMenu.xcstrings`（两项）。中文、英文都写明值，照抄用词表第四张表里审过的，不在这里现写。
  - `Popdo.xcodeproj/project.pbxproj`：`knownRegions` 加 `en`。
  - `Popdo.xcodeproj/xcshareddata/xcschemes/Popdo.xcscheme`：测试动作写死 `language="zh-Hans"`。
  - 照决策 4，`Config/App.xcconfig` 加 `DEVELOPMENT_LANGUAGE = en`；定稿时若改成简体中文就不加。写在 `App-Info.plist` 里无效（试验）。加上以后查一遍：翻译表的源语言仍是 `zh-Hans`，`(ja)`、`(fr)` 启动得到英文，`(zh-Hans-CN)` 仍是中文。
  - `AppTests/NameTests.swift`、`SelectedTextServiceTests.swift`。
- 不许碰：`App-Info.plist` 里服务菜单的 `default`；其他产品源码。
- 主程序包必须同时声明 `zh-Hans` 和 `en`：只声明 `en` 时，底座按「什么都没声明」处理，仍显示中文。

完成标准：

- [ ] 「还没搬的目录」清单已空、没有「待复核」，否则不开工
- [ ] 产物的主程序包里有 `en.lproj` 与 `zh-Hans.lproj`，两份都有显示名与两条用途说明
- [ ] 用 `plutil` 读产物：服务菜单的 `default` 仍是原来的中文
- [ ] `apptest.sh <目录>` 跑「名称与图标」「系统选词」「语言选项」「各主题出图」通过，断言中文的没有变英文
- [ ] `stagecheck build` 的体积写进报告，仍不超过 35 MiB
- [ ] 在副本里回退这一提交后能编译，产物只有中文
