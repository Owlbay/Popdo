# T09 共用控件、选区、实时采集

指派：opus　　依赖：T02、T03、T05（改了 `ActiveLive.swift`）、T06、T08

范围：`Shared/Look`、`Shared/RequestReview`、`Services/Selection`、`Services/LiveCapture`、`Services/StillCapture`、`Services/MicrophoneAccess`，共 110 处左右。

- 不许碰：`Look/SearchParts.swift`（`search-navigation` 正在改，归 T27；清单里单列这一个文件）、`Services/ExternalRequests`（T23）。

照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- `Look/Forms.swift:33` 的标签宽 60 改成同一张表单里按最长的对齐。`Application ID` 要 85。所有表单共用它，中文界面必须逐像素不变。
- `RequestReviewView.swift:71` 录音确认的标签宽 44 同样改。
- 主题名「默认、暖色、冷色」：小样宽 60，英文 Default、Warm、Cool 放得下。
- `Look/TriggerPicker.swift` 的「按一下」不是产品名，译成 Press。
- 选区的提示条、准备条在很窄的选区里也不能超出屏幕。
- `Services/Selection/OverlayParts.swift:100` 有模块级的 `struct Words`，会盖住 `Words.locale`：要用时先改它的名字。

完成标准（另加总览里那五条）：

- [ ] `pkgtest.sh <目录> --filter '^(LookTests|RequestReviewTests|SelectionAccessoryTests|LiveCaptureTests)\.'` 通过；`SelectionTests` 要屏幕，记待补
- [ ] `apptest.sh <目录> -only-testing:AppTests/各主题出图` 通过
