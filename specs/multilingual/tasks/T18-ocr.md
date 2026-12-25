# T18 识字

指派：sonnet　　依赖：T02、T03、T06、T07、T08

范围：`Plugins/OCR`（Vision、QuickCopy、External、Common），92 处。

照[搬一块文字怎么做](README.md#搬一块文字怎么做)，另外：

- 不动：识别语言 `[zh-Hans, en-US]`（`VisionEngine.swift:75`）；发给模型的指令（`ExternalEngine.swift:11`），注明「不译：发给模型」。
- 提示条宽 318 的两处（`QuickCopy.swift:82`、`Vision/RegionCard.swift:8`）和校对窗右栏 432 内的一排（`Vision/ReviewView.swift:109`）没量过，看拉长版定。
- 权限名引用 T06 给的写法，不自己写。

完成标准（另加总览里那五条）：

- [ ] `pkgtest.sh <目录> --filter '^(OCRVisionTests|OCRQuickCopyTests|OCRExternalTests)\.'` 通过或记待补
