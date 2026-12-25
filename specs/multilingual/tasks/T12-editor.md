# T12 编辑

指派：opus　　依赖：T02、T03、T06、T07、T08

范围：`Plugins/Capture/Editor`，155 处。

照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- 顶栏的马赛克条（`EditorBars.swift` 的 `StyleBar`）在最窄的 600 宽窗口里中文刚好放下，英文三处合计 155 变 259。先缩短英文；还不够就把「可能被还原」收成图标加悬停说明，**只在放不下时**这样，中文界面不变。
- 撤销名称（撤销「箭头」一类）写整句，不拼。
- `EditorWindow.swift:334` 的「系统设置 › 隐私与安全性」用 T06 给的路径写法，跟系统语言。
- 旁白的坐标、尺寸、数量多，英文要分单复数；尺寸不加千分位。
- 文件名（`EditorComponent.swift:90、106`）同 T11。

完成标准（另加总览里那五条）：

- [ ] `pkgtest.sh <目录> --filter '^EditorOffscreenTests\.'` 通过，其中有英文下 600 宽窗口顶栏不超出的用例；`CaptureEditorTests` 要屏幕，记待补
