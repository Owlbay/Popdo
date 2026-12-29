import Contracts

/// OCR 这个组件对外用到的编号。组件与清单在 OCRVision，框选取字与外接引擎各自登记一把可缺席的能力。
public enum OcrID {
    public static let component: ComponentID = "ocr.text"
    public static let region: ActionID = "ocr.text.region"
    public static let quickCopy: ActionID = "ocr.text.quickCopy"
    public static let formula: ActionID = "ocr.text.formula"
    public static let clipboard: ActionID = "ocr.text.clipboard"
    public static let recognize: ActionID = "ocr.text.recognize"
    public static let review: ActionID = "ocr.text.review"
    public static let lines: ActionID = "ocr.text.lines"
    public static let stop: ActionID = "ocr.text.stop"
    public static let stopFormula: ActionID = "ocr.text.formula.stop"
}
extension Identifier where Tag == ScopeTag {
    /// 校对窗口。
    public static var ocrReview: Self { "ocr.review" }
}
extension Capability where Service == any OcrEngineSource { public static var ocrEngines: Self { Self("ocr.engines") } }
extension Capability where Service == any QuickCopying { public static var ocrQuickCopy: Self { Self("ocr.quickCopy") } }
/// 只认公式的引擎与它的模型，给「框选公式转 LaTeX」用。没有登记时那个动作不出现。
extension Capability where Service == any FormulaReading { public static var ocrFormula: Self { Self("ocr.formula") } }
