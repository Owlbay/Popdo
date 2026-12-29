import Contracts
import CoreGraphics
import Foundation
import Words

/// 预设颜色。都不透明：遮挡因此不可能选到半透明的颜色，荧光笔的透明度由绘制时统一加。
enum Ink: String, CaseIterable, Codable, Sendable {
    case red, orange, yellow, green, blue, purple, black, white
    var title: String {
        switch self {
        case .red: tr("红色"); case .orange: tr("橙色"); case .yellow: tr("黄色"); case .green: tr("绿色")
        case .blue: tr("蓝色"); case .purple: tr("紫色"); case .black: tr("黑色"); case .white: tr("白色")
        }
    }
    private var rgb: (CGFloat, CGFloat, CGFloat) {
        switch self {
        case .red: Self.hex(0xE5352B); case .orange: Self.hex(0xF28C18); case .yellow: Self.hex(0xF5C400); case .green: Self.hex(0x22A352)
        case .blue: Self.hex(0x1F6FE5); case .purple: Self.hex(0x8A3FD1); case .black: (0, 0, 0); case .white: (1, 1, 1)
        }
    }
    private static func hex(_ value: Int) -> (CGFloat, CGFloat, CGFloat) { (CGFloat(value >> 16) / 255, CGFloat(value >> 8 & 0xFF) / 255, CGFloat(value & 0xFF) / 255) }
    var cgColor: CGColor { CGColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1) }
    /// 压在这个颜色上的字用黑还是用白。
    var isLight: Bool { 0.2126 * rgb.0 + 0.7152 * rgb.1 + 0.0722 * rgb.2 > 0.55 }
}

/// 画布上的一个对象。坐标与尺寸一律为原图像素、左上原点。
struct Mark: Identifiable, Equatable, Sendable {
    enum Shape: Equatable, Sendable {
        case pen([CGPoint]), highlight([CGPoint])
        case line(CGPoint, CGPoint), arrow(CGPoint, CGPoint)
        case rectangle(CGRect), ellipse(CGRect)
        case text(TextBlock)
        case number(Int, at: CGPoint)
        case mosaicBox(CGRect, block: Int), mosaicBrush([CGPoint], block: Int)
        case redaction(CGRect)
        case spotlight(CGRect), measure(CGPoint, CGPoint, scale: CGFloat)
    }
    var id = UUID()
    var shape: Shape
    var ink = Ink.red
    /// 线宽；文字为字号，编号为直径，涂抹马赛克为笔刷宽度。框选马赛克与遮挡不用它。
    var size: CGFloat = 1

    var title: String {
        switch shape {
        case .measure: Tool.measure.title; case .spotlight: Tool.spotlight.title
        case .pen: Tool.pen.title; case .highlight: Tool.highlight.title
        case .line: Tool.line.title; case .arrow: Tool.arrow.title
        case .rectangle: Tool.rectangle.title; case .ellipse: Tool.ellipse.title
        case .text: Tool.text.title; case .number(let number, _): tr("编号 \(String(number))")
        case .mosaicBox, .mosaicBrush: Tool.mosaic.title; case .redaction: Tool.redact.title
        }
    }
    /// 画它的那个工具，决定样式栏给出哪些选项。
    var tool: Tool {
        switch shape {
        case .measure: .measure; case .spotlight: .spotlight
        case .pen: .pen; case .highlight: .highlight; case .line: .line; case .arrow: .arrow
        case .rectangle: .rectangle; case .ellipse: .ellipse; case .text: .text; case .number: .number
        case .mosaicBox, .mosaicBrush: .mosaic; case .redaction: .redact
        }
    }
    /// 绘制层次固定：马赛克只处理底图，遮挡永远盖在最上面，与添加先后无关。
    enum Layer: CaseIterable { case mosaic, ink, redaction }
    var layer: Layer {
        switch shape { case .mosaicBox, .mosaicBrush: .mosaic; case .redaction: .redaction; default: .ink }
    }
    var block: Int? {
        switch shape { case .mosaicBox(_, let block), .mosaicBrush(_, let block): block; default: nil }
    }
    var usesSize: Bool { switch shape { case .mosaicBox, .redaction, .spotlight: false; default: true } }
}

struct TextBlock: Equatable, Sendable {
    var origin: CGPoint
    var string = ""
    /// 换行宽度。新建时到图像右边为止，拖动侧边把手后改成指定的宽度。
    var wrap: CGFloat
}

/// 铺在整张图上的一层文字。是文档的一项设置，不是对象：点不中、拖不动，也不挡住别的标注。
struct Watermark: Codable, Equatable, Sendable {
    /// 平铺：错行铺满；单条：居中一条。
    enum Arrangement: String, Codable, Sendable { case tiled, single }
    enum Spacing: String, CaseIterable, Codable, Sendable { case sparse, medium, dense }
    var text: String
    /// 字号，原图像素。样式条与偏好里那一份以单位计，与 `Style` 相同。
    var size: CGFloat
    var arrangement = Arrangement.tiled
    var ink = Ink.red
    /// 字外加一圈反差色。
    var isOutlined = false
    /// 只对平铺有效。
    var spacing = Spacing.medium
    var opacity: CGFloat = 0.3

    /// 从左上往右下倾斜。
    static let angle = CGFloat.pi / 6
    /// 平铺时相邻两条、相邻两行之间空出多少。
    var gap: CGFloat {
        switch spacing { case .sparse: size * 6; case .medium: size * 3; case .dense: size * 1.5 }
    }
    /// 画不出东西。
    var isBlank: Bool { text.allSatisfy(\.isWhitespace) }

    /// 还没用过时的样子，以单位计。大小与文字工具同档。
    static let initial = Watermark(text: "", size: Style.initial(.text).size)
    static let sizes = Style.tiers(.text), opacities: ClosedRange<CGFloat> = 0.1...1
    /// 只有一行，最多 60 字：粘进来的换行改成空格，多出来的去掉。
    static func line(_ text: String) -> String { String(text.map { $0.isNewline ? " " : $0 }.prefix(60)) }
    /// 从单位换成某张图的像素。
    func scaled(by unit: CGFloat) -> Watermark {
        var scaled = self
        scaled.size *= unit
        return scaled
    }
    /// 不认识的一律换成最接近的。换算过的字号也靠它回到档上。
    var checked: Watermark {
        var checked = self
        checked.text = Self.line(text)
        checked.size = Self.sizes.map(\.size).min { abs($0 - size) < abs($1 - size) }!
        checked.opacity = min(max(opacity, Self.opacities.lowerBound), Self.opacities.upperBound)
        return checked
    }
}

/// 整个文档是一个值：撤销、重做、判断有没有未保存的修改都只是比较和存取这个值。
struct Document: Equatable, Sendable {
    var marks: [Mark] = []
    var patches: [ImagePatch] = []
    /// 已取整。nil 即整张图。
    var crop: CGRect?
    /// nil 即没有。空文字也存成 nil：画不出东西的水印不该占一步撤销，也不该算未保存。
    var watermark: Watermark? {
        get { stamp }
        set { stamp = newValue?.isBlank == true ? nil : newValue }
    }
    private var stamp: Watermark?

    init(marks: [Mark] = [], crop: CGRect? = nil, watermark: Watermark? = nil) {
        self.marks = marks; self.crop = crop
        self.watermark = watermark
    }

    subscript(id: Mark.ID) -> Mark? { marks.first { $0.id == id } }
    mutating func replace(_ mark: Mark) { if let index = marks.firstIndex(where: { $0.id == mark.id }) { marks[index] = mark } }
    /// 由现有编号推出来，撤销后重放因此仍然接得上。
    var nextNumber: Int { (marks.compactMap { if case .number(let number, _) = $0.shape { number } else { nil } }.max() ?? 0) + 1 }
    /// 两份文档之间变了的对象，新旧都算，用来圈出要重画的范围。
    func changes(from old: Document) -> [Mark] {
        let before = Dictionary(uniqueKeysWithValues: old.marks.map { ($0.id, $0) }), after = Dictionary(uniqueKeysWithValues: marks.map { ($0.id, $0) })
        return old.marks.filter { after[$0.id] != $0 } + marks.filter { before[$0.id] != $0 }
    }
}

enum Tool: String, CaseIterable, Sendable {
    case select, pen, highlight, mosaic, redact, line, arrow, rectangle, ellipse, text, number, watermark, crop
    case measure, spotlight, blur, erase, cutout, removeWatermark

    var title: String {
        switch self {
        case .measure: tr("测量"); case .spotlight: tr("聚光"); case .blur: tr("高斯模糊")
        case .erase: tr("用「照片」清理"); case .cutout: tr("智能抠图"); case .removeWatermark: tr("移除水印")
        case .select: tr("选择"); case .pen: tr("画笔"); case .highlight: tr("荧光笔"); case .mosaic: tr("马赛克"); case .redact: tr("遮挡")
        case .line: tr("直线"); case .arrow: tr("箭头"); case .rectangle: tr("矩形"); case .ellipse: tr("椭圆"); case .text: tr("文字")
        case .number: tr("编号"); case .watermark: tr("水印"); case .crop: tr("裁剪")
        }
    }
    var symbol: String {
        switch self {
        case .measure: "ruler"; case .spotlight: "rectangle.inset.filled"; case .blur: "drop.halffull"
        case .erase: "photo"; case .cutout: "person.crop.rectangle"; case .removeWatermark: "eraser"
        case .select: "cursorarrow"; case .pen: "scribble"; case .highlight: "highlighter"; case .mosaic: "checkerboard.rectangle"
        case .redact: "rectangle.fill"; case .line: "line.diagonal"; case .arrow: "arrow.up.right"; case .rectangle: "rectangle"
        case .ellipse: "oval"; case .text: "t.square"; case .number: "1.circle"; case .watermark: "drop"; case .crop: "crop"
        }
    }
    /// 画布有键盘焦点时按一下即选用，这样不用鼠标也能换工具。`code` 是它在标准键盘上的键码，供快捷键设置列出。
    var key: (name: String, code: UInt16) {
        switch self {
        case .measure: ("D", 2); case .spotlight: ("S", 1); case .blur: ("B", 11)
        case .erase: ("E", 14); case .cutout: ("K", 40); case .removeWatermark: ("U", 32)
        case .select: ("V", 9); case .pen: ("P", 35); case .highlight: ("H", 4); case .mosaic: ("M", 46); case .redact: ("X", 7); case .line: ("L", 37)
        case .arrow: ("A", 0); case .rectangle: ("R", 15); case .ellipse: ("O", 31); case .text: ("T", 17); case .number: ("N", 45); case .watermark: ("W", 13); case .crop: ("C", 8)
        }
    }
    /// 截图选区上各动作的 `placement` 由这两份决定。
    static let primary: [Tool] = [.select, .pen, .highlight, .mosaic, .redact]
    static let extra: [Tool] = [.measure, .spotlight, .blur, .erase, .cutout, .removeWatermark]
    static let more: [Tool] = [.arrow, .line, .rectangle, .ellipse, .text, .number, .watermark, .crop] + extra
    var isFilter: Bool { self == .blur || self == .cutout }
    /// 编辑窗口顶栏从左到右，与截图选区同一次序。
    static let bar = primary + more
}

/// 工具的当前样式。尺寸以「单位」计，画到图上时乘以画布的单位换成像素：同一支笔在大图、小图上看起来差不多粗。
struct Style: Equatable, Sendable {
    var ink: Ink
    var size: CGFloat
    /// 马赛克：涂抹还是框选。
    var isBrush = false
    var block: CGFloat = 10

    static let blocks: ClosedRange<CGFloat> = 4...40
    static func initial(_ tool: Tool) -> Style {
        switch tool {
        case .highlight: Style(ink: .yellow, size: 16)
        case .mosaic: Style(ink: .black, size: 32)
        case .redact: Style(ink: .black, size: 1)
        case .text: Style(ink: .red, size: 24)
        case .number: Style(ink: .red, size: 30)
        default: Style(ink: .red, size: 4)
        }
    }
    struct Tier: Equatable, Sendable { let title: String, size: CGFloat }
    /// 粗细、字号或大小的三档，从小到大，默认是中间那档；空即这个工具没有尺寸。`title` 供旁白念。
    static func tiers(_ tool: Tool) -> [Tier] {
        let (titles, sizes): ([String], [CGFloat]) = switch tool {
        case .select, .redact, .watermark, .crop, .measure, .spotlight, .blur, .erase, .cutout, .removeWatermark: ([], [])   // 水印的在 `Watermark.sizes`
        case .highlight: ([tr("细"), tr("中"), tr("粗")], [10, 16, 28])
        case .mosaic: ([tr("小"), tr("中"), tr("大")], [16, 32, 56])
        case .text: ([tr("小字"), tr("中字"), tr("大字")], [16, 24, 36])
        case .number: ([tr("小"), tr("中"), tr("大")], [22, 30, 44])
        default: ([tr("细"), tr("中"), tr("粗")], [2, 4, 7])
        }
        return zip(titles, sizes).map(Tier.init)
    }
}
/// 各工具上次用的样式。同一次启用期间，几张画布共用。
@MainActor @Observable final class StyleBook {
    private var styles: [Tool: Style] = [:]
    subscript(tool: Tool) -> Style {
        get { styles[tool] ?? .initial(tool) }
        set { styles[tool] = newValue }
    }
    /// 水印工具的文字与样式，以单位计。图上有没有水印不在这里。
    var watermark = Watermark.initial { didSet { if watermark != oldValue { keepWatermark(watermark) } } }
    /// 存起来，下次还在。
    @ObservationIgnored var keepWatermark: (Watermark) -> Void = { _ in }
}
