# U16 编辑窗口

指派：opus　　依赖：U04、U15

背景：编辑窗口改成一条顶栏加整块画布：工具都在顶栏，样式条、缩放条、结果提示浮在画布上。关闭询问的按钮次序也要换，而现在的代码按「第几个按钮」判断结果，不改会丢内容。依赖 U04 只是因为都改 `AppTests/CaptureFlowTests.swift`，排在它后面。

## 范围

要改的文件：`Packages/Toolkit/Sources/Plugins/Capture/Editor/EditorWindow.swift`、`EditorBars.swift`、`EditorComponent.swift`（追加一行固定键「选图片 ⌘O」；标题与文件名的生成第 81 行；提示文案第 73 行；第 98-102 行生成未保存项的地方）、`Document.swift`（只新增编辑窗口自己的工具次序，不动 `Tool.primary`、`Tool.more`）；`Packages/Toolkit/Tests/CaptureEditorTests/SessionTests.swift`；`AppTests/EditorTests.swift`、`AppTests/CaptureFlowTests.swift`（第 177、228 行「已复制，可以继续编辑」）。

不许碰：U15 改过的画布文件的行为（只调用）；`Plugins/Capture/Shot`、`Pin`；`App/`。

可参照：现有的顶栏生成 `EditorBars.swift:37-41`（首层）、`:74`（更多）；关闭询问 `EditorWindow.swift:277-290`；窗口尺寸 `:93`、`:335`、`:342`；文件名的写法 `Shot.swift:209-214`。

## 照哪些画板

Editor、EditorDark、EditorBad、LongEditMore、LongEditMosaic（浮条）、LongEditCrop（浮条）、LongAsk 左上格、LongStates 末两格（剪贴板里没有图片、图片打不开）。LongEditor（长图概览）不做。

## 要点

- 见规格「11 编辑窗口」的「窗口」「浮在画布上的三样」「关闭询问」。
- 先做顶栏的小样：红绿灯与工具同一行，不直接挪红绿灯。确认拖动窗口、双击标题栏、全屏、macOS 15 都正常后再往下做；做不到就停下报告，不退回两行布局。
- 编辑窗口的首层工具用自己的一份次序（10 个），截图选区那份不变。
- 变窄时的收起次序、最小宽 600、默认至少 760。
- 裁剪中停用复制、钉住、识字、保存、复制并关闭和 ⌘C、⌘S、⌘⏎（状态由 U15 提供；⌘C 在 `EditorWindow` 的 `copy` 里拦）。裁剪浮条去掉「还原整张图」按钮（`EditorBars.swift:126`）。
- 未保存项（`EditorComponent.swift:98-102`）填上 U02 加的三项：说明「编辑中」、缩略图、保存后的位置。`saveImage` 成功时记下存到了哪里，位置闭包读它。
- 关闭询问：按钮 不保存、取消、保存…，结果按按钮身份判断。
- 结果提示：成功 1.5 秒撤下，失败留到下次修改；保存失败带「换个位置…」「重试」；「磁盘已满」按错误码判断。
- 窗口里的「选图片… ⌘O」「打开剪贴板图片」：每张图另开一扇窗；打开面板开着时关闭功能，面板要收起、账上归零。两种失败的浮条照 LongStates 末两格，都带 ×，可手动关掉。
- 浮条以外的画布不拦鼠标。

## 要改的现有测试

- 包：`CaptureEditorTests/SessionTests.swift` 里断言工具排、窗口最小尺寸、关闭询问按钮、标题「标注图片 N」、「已复制，可以继续编辑」的用例。
- 应用：`AppTests/EditorTests.swift` `:80`（「已复制，可以继续编辑」）、`:111` `主菜单的撤销_重做_拷贝在画布_输入框里都到位`、`:130` `真实按键连按Esc不丢修改_CmdW也会问_不保存后焦点交还原应用`（按钮名与次序）；`AppTests/CaptureFlowTests.swift:177`、`:228`。`:143` `退出时逐项询问_…` 本卡保持通过，改写归 U12。
- 新增用例见规格 B20 里属于窗口的几条，另加：裁剪中 ⌘C 不生效、浮条上没有「还原整张图」；未保存项带说明和缩略图，保存成功后位置闭包返回存到的地方、保存前返回空。

## 完成标准

- [ ] `cd Packages/Toolkit && swift test` 全部通过。
- [ ] `xcodebuild -scheme MacToolkit -destination 'platform=macOS,arch=arm64' test` 全部通过。
- [ ] `grep -n "实色遮挡\|拷贝\|标注图片\|可以继续编辑\|没有启用\|还原整张图" Packages/Toolkit/Sources/Plugins/Capture/Editor/*.swift` 无输出。
- [ ] 报告里写明顶栏小样用的做法，以及哪些情况没能实测。
