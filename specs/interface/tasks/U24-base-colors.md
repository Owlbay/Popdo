# U24 底座与截图换用颜色名，加扫描

归属：底座　　指派：sonnet　　依赖：U21、F12、T06（F06、F11 已由 U21 等过）

背景：底座和截图三个组件里还有自己写的颜色、系统的底色和次要色，换主题时会停在旧样子。逐处换成 `Look` 的名字，并加一条扫描，防止以后又写死。

## 范围

要改的文件（只改颜色，不改排版和行为）：
- `App/Settings/`：`SidebarView.swift`、`FirstRun/`、`Features/`、`PermissionsData/`、`Unsaved/UnsavedSheet.swift`；`App/ShortcutSettings/`；`App/Shell/Search/SearchView.swift`、`SearchPanel.swift`（只改窗口底色）；`App/Shell/System/SystemNotices.swift`。
- `App/Settings/TapSettingsWindow.swift`：只把 `.textBackgroundColor` 那一行换成 `page`，窗口结构归 U23。
- 开工时已合入 `App/` 的其他目录（T06、T09、T14 各自的新目录等）：扫描报出来的，只改颜色。
- `Packages/Toolkit/Sources/Services/Selection/`、`Sources/Shared/RequestReview/`、`Sources/Plugins/Capture/{Shot,Editor,Pin}/`。
- 新建 `Packages/Toolkit/Tests/ContractsTests/ColorNamesTests.swift`，套件「界面颜色」；新建 `AppTests/ThemeRenderTests.swift`，套件「各主题出图」。

不许碰：`Look/`（缺名字就停下报告）；`App/Settings/General/`、`App/Appearance/`（U22）；`App/Shell/System/SystemPrompts.swift`（登记为例外「系统提示窗里的内容」）；`Sources/Services/LiveCapture`、`Sources/Plugins/Capture/{Common,Scroll}` 和其余插件（U25）；`App/Shell/StatusMenu.swift` 的取色。

可参照：扫源码的写法 `Tests/ContractsTests/WordingTests.swift`。

## 照哪些画板

Search（浮条底）、Pins（提示）、Editor、EditorDark、SettingsShot、SettingsShotDark。

## 要点

- 名字对照见规格第 2 节的两张表；扫描规则与例外类别见第 4 节。
- 贴图提示的材质换成 `FloatingPlate`，圆角 8。搜索面板不套 `FloatingPlate`：删掉 `PanelBackground`，窗口设成非不透明、底色用 `plate`，圆角、阴影、高度变化仍由系统窗口管。做法与退路见规格第 5、11 节。
- `ShortcutsPage.swift:125`、`Features/FeatureParts.swift:82` 的选中底换成 `Look` 的「选中的行」，行号以合入后的为准。
- 贴图提示失败用 `failure`，完成用 `success`。
- 压暗、黄框外圈换成固定色的名字，数值不变，选区的像素测试原样通过。
- 文字贴图的绘制不改，登记为例外：它要进导出，只许用系统色和固定值。
- 扫描先管 `App/`、`Sources/Core`、`Sources/Services`（除 `LiveCapture`）、`Sources/Shared`（`Look/` 只跳过规格列的四个颜色数据文件）和 `Capture/{Shot,Editor,Pin}`，范围写成一处常量，U25 扩到全部。`Sources/TestSupport` 始终不扫。
- `.secondary` 不分位置一律拦；测试自带正反样例，见规格第 4 节。
- 次序：T06 在本卡之前，T08、T09 在本卡之后。开工前确认没有人正在改同一批文件。

## 要改的现有测试

`AppTests/PinTests.swift`、`SearchTests.swift` 里若断言了材质或颜色才改。其余不变。

## 完成标准

- [ ] 「界面颜色」在本卡范围内通过；例外表每行有类别，多余的行会让测试失败。
- [ ] 本卡改到的每个界面，用 `Offscreen` 验证「先按默认建好再换到暖色」与「直接按暖色建」画出来一样，浅深各一次。
- [ ] 文字贴图、标注存出的图在三套主题下逐像素相同（规格 C12 的这一部分）。
- [ ] 不要屏幕：`swift test` 全部通过；改到的应用界面放进新套件「各主题出图」（不带 `.ownsScreen`），`xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test -only-testing:AppTests/各主题出图` 通过。
- [ ] 要屏幕，由主会话在用户离开电脑后跑：应用测试全量通过。builder 不跑，在报告里写「待主会话跑」。
