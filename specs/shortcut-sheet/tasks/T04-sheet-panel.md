# T04 整表面板

指派：opus　　依赖：T01、T03

背景：本功能的主体。把 680 宽的搜索列表换成铺满屏幕大部分的多栏整表（规格第 3–6 节）。动作、入口、编号都不变。

范围：

- 要改：`Packages/Toolkit/Sources/Plugins/Shortcuts/Map/` 的 `MapPanel`、`MapView`、`MapModel`、`MapList`、`MapComponent`，与它的 `Localizable.xcstrings`；`Tests/ShortcutsMapTests/`；`AppTests/ShortcutMapTests.swift` 里跟着变的断言。旧的列表代码整个换掉，不留两套。
- 不许碰：`Look`、`KeyDirectory`、`MenuKeys`、契约、`App/ShortcutSettings`。`FloatingPanel` 缺什么写进报告，不改它。
- 可参照：现在的 `MapPanel`（输入法、按键查找、松手恢复全局键的处理照搬，都是踩过坑的）；`FloatingPanel.place(_:)` 给出自己的摆放规则。
- 照画板：SheetPanel、SheetPanelDark、SheetFind、SheetConflict、SheetEnd、SheetStates。

要点：

- 分栏只用 T03 的结果，视图里不再算尺寸。每栏一个普通纵向排列，不用 `LazyVGrid`。
- 打开照规格第 5 节：齐了一次画好；0.3 秒的等待用可替换的时钟；重试给 5 秒。目录的几步仍不能同时进行。
- 查找时**行的次序、分栏、面板大小都不变**，只改明暗与底色。输入框一直在、一直有焦点，没有字也没在组词时看不见；不要移出再放回，会丢焦点、断组词。
- 底栏左边一次只写一样，次序照规格第 6 节，写成模型里的一个枚举，好测。
- 冲突行的原因只用 `KeySnapshot.reason(for:)`，不自己拼。
- 灰、淡、橙三种样子不能只靠颜色：旁白念「现在不能用」；冲突有图标和字。
- 存储里原来的「各组是否展开」不再读写；`storedData` 说明这张卡先改成空，T06 再加开关那一项。
- 现有测试：收展、分两步显示、记住展开这几类随功能去掉；其余（冲突成对、归属次序、去处、权限、按键查找、输入法、收起后不留东西）改成新界面继续测，不能因为难改就删。报告里列出删了哪些、为什么。
- 测试不显示窗口，照现有 `PanelTests` 的写法。
- 新的句子照 `scripts/languages/README.md` 并表、写英文。

完成标准：

- [ ] `swift test --package-path Packages/Toolkit --filter ShortcutsMapTests` 通过，包含规格验收标准里「分栏、打开、查找、收起」几条
- [ ] `swift test --package-path Packages/Toolkit --filter ContractsTests` 通过（依赖方向、用词、多语言）
- [ ] 把 SheetPanel、SheetFind、SheetConflict 三种内容用现有离屏渲染的办法出图，深浅各一张，与画板并排放进报告
- [ ] `xcodebuild -scheme Popdo -destination 'platform=macOS,arch=arm64' build` 成功
