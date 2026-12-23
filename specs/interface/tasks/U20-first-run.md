# U20 首次打开窗口（先不接入）

指派：sonnet　　依赖：U03、U11

背景：首次打开现在是设置窗里的一页，而且一打开就记成「已欢迎」。改成一扇独立的小窗：列出有建议键的动作，各带开关，点「开始」才注册；直接关掉等于跳过，什么键都不注册。这张卡做窗，接入归 U12。编号排在最后是因为它是从 U12 里拆出来的。

## 范围

要改的文件：
- 新建 `App/Settings/FirstRun/`。
- 新建 `AppTests/FirstRunTests.swift`，套件「首次打开」。

不许碰：`App/Shell/Settings/WelcomePage.swift`、`App/Shell/AppDelegate.swift`（第 32-34 行的写入时机归 U12 改）、`App/Composition/`、`App/ShortcutSettings/`、`Packages/`。

可参照：建议键的来源与采用 `App/ShortcutSettings/ShortcutModel.swift:285`（`previewSuggestions`）、`:292`（`propose`）；键帽控件（U11）；品牌图形（`Look`）。

## 照哪些画板

First、FirstDark。BaseFirstCustom、BaseFirstSearch、BaseFirstShot、BaseFirstHistory 不做（归 T08、T22）。

## 要点

- 见规格「7.5 首次打开」。
- 行的来源：目录里有建议键、且功能已交付的动作。现在是两行：搜索 ⌃⌘J、区域截图 ⌃⌘S。不显示用途四格。
- 对外给两个结果：点了「开始」（附上打开的那几项），或关窗。「已欢迎」标记由调用方在拿到结果后写，本卡不写。
- 开关默认开；用户动过就不再跟随功能勾选（本轮没有功能勾选，留好这个状态即可）。
- 键被占用：该行写「组合键不可用」，键帽可当场改。窗里改的键只记在本窗的草稿里：U11 的键帽控件把录到的组合交回来，本卡不调 `hotkeys.bind`、不写偏好。冲突只做预检，用 `HotkeyCenter.preview`（只算不改）。点「开始」时把打开的那几项连同草稿里的组合一起交给调用方，由调用方一次绑定。

## 要改的现有测试

无。新增「首次打开」套件，内容见规格 B17，含「改过键再关窗，绑定和注册都不变」（其中「已欢迎只在关窗或开始后写入」「搜索首次设置…能再次打开」两条归 U12）。

## 完成标准

- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过，含「首次打开」。
- [ ] `cd Packages/Toolkit && swift test` 全部通过。
- [ ] `git diff --stat` 里没有已有文件的改动。
