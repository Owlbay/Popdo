# T02 公式模型的下载、核对与存放

指派：opus　　依赖：T01

背景：规格第 2 到 4 节。这张卡只做好 `FormulaModelStore` 并单独测试，不接进应用；应用仍用随包的模型，照常能用。

范围：

- 新增 `Packages/Toolkit/Sources/Plugins/OCR/Formula/` 里的固定清单与 `FormulaModelStore`；`FormulaModel.swift` 能从指定目录加载。
- 新增 `Packages/Toolkit/Sources/Plugins/OCR/Common/` 里的 `FormulaReading`、`FormulaModelState`、`FormulaModelFailure`。能力 `ocr.formula` 的类型留给 T03 换。
- `Packages/Toolkit/Package.swift` 只给 `OCRFormula` 那一行加 `Updates`。
- `Packages/Toolkit/Tests/OCRFormulaTests/` 新增一个测试文件。
- 不许碰：`OCR/QuickCopy/` 与它在 `Package.swift` 里的那一行；`OCR/Vision/`；`App/`；模型文件。
- 清单由参数传入，测试用几个字节的假文件；网络、目录、空间都由参数给。
- 可参照：`Updater.download` 的失败清理；`UpdatesTests/Bench.swift` 的假网络。

完成标准：

- [ ] `make test T=OCRFormulaTests` 通过，含规格 A3 里除「真的权重」和「清单与仓库一致」以外的各条
- [ ] `make check` 通过
