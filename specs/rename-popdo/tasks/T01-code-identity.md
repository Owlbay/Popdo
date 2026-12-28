# T01 工程、代码与标识改名

指派：opus　　依赖：无

背景：用 `rename.py` 把代码里的两个旧名一次换成 Popdo。工程名、模块名、测试导入互相牵连，所以是一个提交。行号会随合并变化，开工时以重新搜索的结果为准。

范围：

- 要改
  - `MacToolkit.xcodeproj` → `Popdo.xcodeproj`（用 `git mv`），含 target、产物、`remoteInfo` 与 scheme 文件名和内容。
  - `Config/App.xcconfig`、`AppTests.xcconfig`、`App-Info.plist`。
  - `App/`、`AppTests/`、`Packages/Toolkit/` 里规格第 1 节列出的各项，包括 `@testable import`、注释里的命令和路径。
  - `App/Settings/TapSettingsWindow.swift` → `PopdoSettingsWindow.swift`，含类型名与窗口记录名。
  - 核对旧名的测试：`NameTests`、`FormalValuesTests`、`BoundaryTests`、`SettingsFrameTests`、`WordingTests`、`ShortcutTests`。
  - 合并后新增的同类位置，例如多语言的 `TAP_LANGUAGE`、英文表里的产品名。
- 不许碰：组件 ID、动作 ID、设置格式；`Packages/Toolkit` 的包名；`specs/`、`docs/design/`、`docs/research/`、`README.md`、`docs/history/prd.html`（归 T03）；`Verification/StageReports/` 里已有的报告；用户 `~/Library` 下的数据。

要点：

- `AppDelegate` 的路标 subsystem 与 `StageCheck/Signposts.swift` 必须相同。
- `NSPortName` 必须等于可执行文件名。
- 热键标记的产品代码与 `ShortcutTests` 里的数值一起改。
- `WordingTests` 的禁用词留着「MacToolkit」，临时文件名的例外去掉。
- 不加读取旧名、旧目录的兼容代码。
- 不启动外壳、不安装。新标识若先产生了设置或数据，T04 的脚本会停下。应用测试的宿主若写了新标识的设置，记下键名交给 T04，不自行删除。

完成标准：

- [ ] 规格 A1 至 A5 通过；A2 中 `docs/design`、`README.md` 的部分留给 T03
- [ ] `git diff --stat -M` 里改名的文件显示为改名，没有整份重写
- [ ] 测试数量与改名前相同
- [ ] 提交后再运行一次 `rename.py`，输出「改了 0 个文件」
