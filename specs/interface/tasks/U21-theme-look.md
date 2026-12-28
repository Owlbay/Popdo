# U21 主题数据与颜色用途名

归属：底座　　指派：opus　　依赖：F06、F11（两张卡都往 `Look/` 加了文件，要等它们合入后一次换完）

背景：同一组颜色现在散在 12 个文件里各抄一份，换主题时会漏。先在 `Look` 里把主题做成一份数据，把用途名公开，后面的卡只管换名字。这张卡做完，默认主题下只有共用件的次要文字变深一点，其余不变。

## 范围

要改的文件：
- `Packages/Toolkit/Sources/Shared/Look/`：新建 `Theme.swift`（主题与当前主题）、`Themes.swift`（三套数据与增强对比度的那一组）、`FixedColors.swift`（固定色）；改 `Colors.swift`、`Settings.swift`、`FloatingBar.swift`、`StatusStrip.swift`、F11 的 `SearchParts.swift`，以及 F06 的 `TriggerPicker.swift` 里若有的颜色。`FloatingBarButton.Kind` 的 `.secondary` 改名 `.plain`。
- `Packages/Toolkit/Package.swift`：`RequestReview`、`ToolkitTestSupport` 两行各加 `"Look"`。这一行由主会话合入。
- 新建 `Packages/Toolkit/Sources/TestSupport/Themed.swift`、`Packages/Toolkit/Tests/LookTests/ThemeTests.swift`；`LookTests.swift` 只改名字变了的地方。

不许碰：`App/`、`Sources/Core`、`Sources/Services`、`Sources/Plugins`、`Sources/Shared/RequestReview`（换名字归 U24、U25）。`Look/` 平时只许加新文件，这次改已有文件要先告诉主会话。`framework.md` 的归属表由主会话在开工前改好（规格第 10 节）。

可参照：现有取色 `Look/Colors.swift`；监听辅助功能开关 `Look/FloatingBar.swift` 的 `wantsSolid`。

## 照哪些画板

无新画板。默认主题的数值等于 `docs/design/lib.py` 的 `L`、`D`。

## 要点

- 见[外观与主题](../theme.md)第 2 至 5 节：用途名、三套数值、SwiftUI 与 AppKit 两边各怎么取色、增强对比度的一组。
- 两边取色的方式不同是有意的，不要统一成一种：SwiftUI 只认颜色对象换没换；AppKit 的颜色存在属性里，对象要一直是同一个。
- 当前样子有三项：主题、增强对比度、降低透明度。任何一项变了，SwiftUI 那边都要换一批新的颜色对象：只在换主题时换的话，开关增强对比度时 SwiftUI 全部停在旧色（实测）。读取要线程安全。
- 给应用层和测试用的入口标 `@_spi(Appearance) public`：全部主题（编号、名称、浅深两份颜色，U22 画小样要用）、读和设当前样子、「跟上当前样子」。用途名、固定色、选中的行的底是普通 `public`。
- 「跟上当前样子」要能接窗口，也能接单个视图：递归标成要重画，窗口再重设底色。U22、`Themed.swift`、各包测试都用它。
- 「选中的行」的底（规格第 2 节）在 `Look` 里做成一个，带「有没有焦点」一个参数；12% 与 60% 两个数只写一处，对比度测试从同一处取。
- `plate` 自己看「降低透明度」「增强对比度」决定是否不透明，`solidPlate` 随之去掉。`FloatingPlate` 自己听通知的那段留着。
- 现有公开名 `warning`、`warningFill`、`failure`、`success`、`brandYellow`、`brandInk` 不改名，调用处不用动。
- 增强对比度的加强描边只加在 `Look` 自己的共用件上：卡片组、键帽、加号按钮、次要按钮、浮条底板。
- 增强对比度、降低透明度由外面设进来，测试也从这里改：真开关不能动。启动时的初值读 `NSWorkspace`。
- 当前主题是全局的，测试会并行。`Themed.swift` 给一个「换上某主题，跑一段，再还原」的方法，里面不许挂起；所有要换主题的测试都用它。

## 要改的现有测试

`LookTests`「外观颜色」「浮条」数值不变，改内部名；`isPrimary: false` 的按钮随枚举改名。新增套件「主题数据」「主题对比度」「换主题跟得上」。

## 完成标准

- [ ] 规格 C02、C03、C04 通过，C04 覆盖 `Look` 的全部共用件，含 `SearchParts.swift` 与增强对比度、降低透明度的开和关。
- [ ] `Look/` 里除 `Colors.swift`、`Theme.swift`、`Themes.swift`、`FixedColors.swift` 外，没有规格第 4 节禁止的写法（U24 的扫描会查）。
- [ ] 在任一插件里临时写一句读全部主题的代码，编译不过；试完撤掉，结果写进报告。
- [ ] `cd Packages/Toolkit && swift test` 全部通过，「依赖方向」不用改规则。
- [ ] 要屏幕，由主会话在用户离开电脑后跑：应用测试全量通过。builder 不跑，在报告里写「待主会话跑」。
- [ ] 试着在数组末尾临时加第四套主题：只改 `Themes.swift` 一个文件就能编译，对比度检查自动包含它。试完撤掉，在报告里写结果。
