import Contracts
import CoreGraphics
import Foundation
@testable import OCRCommon
import OCRTestSupport
import Testing

private func lines(_ boxes: [(String, CGFloat, CGFloat, CGFloat)]) -> [OcrLine] {
    boxes.enumerated().map { OcrLine(id: $0, $1.0, confidence: 1, frame: CGRect(x: $1.1, y: $1.2, width: $1.3, height: 20)) }
}

/// 几栏等宽的行，一排一排地给。
private func grid(_ names: [String], rows: Range<Int>, step: CGFloat, drop: CGFloat = 0) -> [(String, CGFloat, CGFloat, CGFloat)] {
    var boxes: [(String, CGFloat, CGFloat, CGFloat)] = []
    for row in rows { for (column, name) in names.enumerated() { boxes.append(("\(name)\(row)", CGFloat(column) * step, CGFloat(row) * 30 + CGFloat(column) * drop, 200)) } }
    return boxes
}

@Suite struct 阅读顺序 {
    @Test func 单栏自上而下_同一排从左到右() {
        let result = Layout.arrange(lines([("三", 0, 80, 200), ("二", 120, 41, 60), ("一", 0, 0, 200), ("甲", 0, 38, 60)]))
        #expect(result.lines.map(\.text) == ["一", "甲", "二", "三"] && result.order == .certain)
    }
    @Test func 双栏按栏排_不说顺序可靠() {
        let result = Layout.arrange(lines(grid(["左", "右"], rows: 0..<3, step: 300, drop: 4)))
        #expect(result.lines.map(\.text) == ["左0", "左1", "左2", "右0", "右1", "右2"] && result.order == .uncertain(.columns))
    }
    @Test func 三栏也按栏排() {
        let result = Layout.arrange(lines(grid(["0-", "1-", "2-"], rows: 0..<2, step: 300)))
        #expect(result.lines.map(\.text) == ["0-0", "0-1", "1-0", "1-1", "2-0", "2-1"] && result.order == .uncertain(.columns))
    }
    @Test func 一排里隔得很开的键与值不算多栏() {
        let result = Layout.arrange(lines([("姓名", 0, 0, 40), ("小明", 300, 0, 40), ("说明文字占满整行", 0, 30, 340)]))
        #expect(result.lines.map(\.text) == ["姓名", "小明", "说明文字占满整行"] && result.order == .certain)
    }
    @Test func 栏间隔不够宽不算多栏() {
        #expect(Layout.arrange(lines(grid(["a", "b"], rows: 0..<3, step: 230))).order == .certain)
    }
    @Test func 通栏标题与页脚之间按栏读_仍要校对() {
        let body = grid(["左", "右"], rows: 1..<4, step: 300, drop: 3)
        let result = Layout.arrange(lines([("标题", 0, 0, 500)] + body + [("页脚", 0, 120, 500)]))
        #expect(result.order == .uncertain(.columns))
        #expect(result.lines.map(\.text) == ["标题", "左1", "左2", "左3", "右1", "右2", "右3", "页脚"])
    }
    @Test func 通栏分隔的两排键值仍然逐排读() {
        let values = grid(["键", "值"], rows: 0..<3, step: 300)
        let result = Layout.arrange(lines(Array(values.prefix(2)) + [("下一节", 0, 30, 500)] + Array(values.suffix(2))))
        #expect(result.lines.map(\.text) == ["键0", "值0", "下一节", "键2", "值2"])
    }
    @Test func 有一行没有位置就保持原序() {
        var some = lines([("二", 0, 30, 100), ("一", 0, 0, 100)])
        some[0].frame = nil
        let result = Layout.arrange(some)
        #expect(result.lines.map(\.text) == ["二", "一"] && result.order == .unknown)
        #expect(Layout.arrange([]).order == .certain)
    }
}

@Suite struct 拼文字 {
    @Test func 保留换行_一行一行() { #expect(TextJoiner.text(Recognition.of(["a", "b"]).lines, .keepLines) == "a\nb") }
    @Test func 合并段落_中文直接相接_英文补空格_间隙大另起一段() {
        let some = lines([("登录失败，", 0, 0, 100), ("请重试", 0, 24, 100), ("Permission", 0, 90, 100), ("denied by-", 0, 114, 100), ("host", 0, 138, 100)])
        #expect(TextJoiner.text(some, .mergeParagraphs) == "登录失败，请重试\nPermission denied by- host")
        #expect(TextJoiner.text(lines([("错误码", 0, 0, 100), ("E42", 0, 24, 100)]), .mergeParagraphs) == "错误码E42")
    }
    @Test func 换到下一栏顶上时另起一段() {
        #expect(TextJoiner.text(lines([("left end", 0, 90, 100), ("right top", 300, 0, 100)]), .mergeParagraphs) == "left end\nright top")
    }
    @Test func 没有位置时每行自成一段() { #expect(TextJoiner.text(Recognition.of(["a", "b"], hasFrames: false).lines, .mergeParagraphs) == "a\nb") }
}

@Suite struct 可信 {
    @Test func 全部成立才可信() {
        #expect(isTrusted(.of(["a"])) && isTrusted(.of(["a"], confidence: 0.9)))
        #expect(!isTrusted(.of([])) && !isTrusted(.of(["a"], confidence: 0.89)) && !isTrusted(.of(["a"], confidence: nil)))
        #expect(!isTrusted(.of(["a"], order: .uncertain(.columns))) && !isTrusted(.of(["a"], order: .uncertain(.seam))) && !isTrusted(.of(["a"], order: .unknown)))
        var external = Recognition.of(["a"])
        external.isOnDevice = false
        #expect(!isTrusted(external))
    }
    @Test func 一行不够就都不可信() {
        var some = Recognition.of(["a", "b"])
        some.lines[1].confidence = 0.5
        #expect(!isTrusted(some))
    }
}

@Suite struct 偏好 {
    @Test func 默认保留换行_缺的键用默认_多的键不管() throws {
        #expect(OcrPreferences().copyStyle == .keepLines)
        #expect(try JSONDecoder().decode(OcrPreferences.self, from: Data(#"{"other":1}"#.utf8)) == OcrPreferences())
        #expect(try JSONDecoder().decode(OcrPreferences.self, from: Data(#"{"copyStyle":"mergeParagraphs"}"#.utf8)).copyStyle == .mergeParagraphs)
    }
    @Test func 交出去的行评分与位置原样带上() {
        let line = OcrLine(id: 0, "a", confidence: nil, frame: nil).textLine
        #expect(line.confidence == nil && line.frame == nil && line.translation == nil)
    }
}
