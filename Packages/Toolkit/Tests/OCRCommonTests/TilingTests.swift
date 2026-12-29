import CoreGraphics
@testable import OCRCommon
import Testing

/// 从左到右等宽地摆一行，按词分开；`from`、`to` 之外的看不见，与切块后引擎看到的一致。
private func line(_ text: String, x: CGFloat = 0, y: CGFloat, advance: CGFloat = 10, height: CGFloat = 20, in tile: Tile, confidence: Double? = 1) -> TileLine? {
    let parts = TileLine.words(of: text).map { word in
        let from = text.distance(from: text.startIndex, to: word.range.lowerBound), count = text.distance(from: word.range.lowerBound, to: word.range.upperBound)
        return TileLine.Part(String(text[word.range]), space: word.space, frame: CGRect(x: x + CGFloat(from) * advance, y: y, width: CGFloat(count) * advance, height: height))
    }.filter { $0.frame.minX >= tile.frame.minX && $0.frame.maxX <= tile.frame.maxX && $0.frame.minY >= tile.frame.minY && $0.frame.maxY <= tile.frame.maxY }
    return parts.isEmpty ? nil : TileLine(parts, confidence: confidence)
}
private func join(_ lines: [(text: String, x: CGFloat, y: CGFloat)], width: CGFloat, height: CGFloat) -> (texts: [String], isCut: Bool) {
    let result = Stitcher.join(Tile.grid(over: CGRect(x: 0, y: 0, width: width, height: height), scale: 1).map { tile in
        (tile, lines.compactMap { line($0.text, x: $0.x, y: $0.y, in: tile) })
    })
    return (Layout.arrange(result.lines).lines.map(\.text), result.isCut)
}

@Suite struct 切块 {
    @Test func 边长按每点像素数取_夹在上下限之间() {
        #expect([0.5, 1, 1.5, 2, 3].map { Tile.edge(scale: $0) } == [768, 768, 1152, 1536, 1536])
    }
    @Test func 不超过一块就不切() {
        let area = CGRect(x: 0, y: 0, width: 1536, height: 900)
        #expect(Tile.grid(over: area, scale: 2) == [Tile(column: 0, row: 0, frame: area, core: area)])
    }
    @Test func 核心区拼起来恰好是整张图_每块不超过边长() {
        let tiles = Tile.grid(over: CGRect(x: 0, y: 0, width: 3024, height: 1964), scale: 2)
        #expect(tiles.count == 6 && tiles.map(\.frame.minX).prefix(3) == [0, 1152, 1488])
        #expect(tiles.allSatisfy { $0.frame.width <= 1536 && $0.frame.height <= 1536 && $0.frame.contains($0.core) })
        #expect(tiles.reduce(CGFloat(0)) { $0 + $1.core.width * $1.core.height } == CGFloat(3024 * 1964))
        for a in tiles { for b in tiles where a != b { #expect(a.core.intersection(b.core).width * a.core.intersection(b.core).height == 0) } }
    }
    @Test func 只识别一块时_块都落在那一块里() {
        let area = CGRect(x: 300, y: 200, width: 1000, height: 700)
        #expect(Tile.grid(over: area, scale: 1).allSatisfy { area.contains($0.frame) } && Tile.grid(over: area, scale: 1).count == 2)
    }
    @Test func 中文按字_英文按词分开_空白跟着后一个词() {
        let text = "报错 exit 1，重试", words = TileLine.words(of: text)
        #expect(words.map { String(text[$0.range]) } == ["报", "错", "exit", "1", "，", "重", "试"])
        #expect(words.map(\.space) == ["", "", " ", " ", "", "", ""])
    }
}

@Suite struct 接缝 {
    @Test func 双栏里同文不同位置的两行都保留() {
        var lines: [(text: String, x: CGFloat, y: CGFloat)] = []
        for row in 0..<4 { for x: CGFloat in [20, 900] { lines.append(("same text here", x, CGFloat(20 + row * 40))) } }
        let result = join(lines, width: 1200, height: 400)
        #expect(result.texts == Array(repeating: "same text here", count: 8) && !result.isCut)
    }
    @Test func 重叠带里的行只出现一次() {
        // 768 高的块之间重叠 192，每隔 7 点放一行，压在边界上的、只在重叠带里的都有。
        for y in stride(from: CGFloat(500), to: 860, by: 7) {
            let result = join([("only once", 20, y)], width: 700, height: 1400)
            #expect(result.texts == ["only once"] && !result.isCut, "\(y)")
        }
    }
    @Test func 重叠带里的整行只有相邻块认到时也要保留并提示校对() {
        let tiles = Tile.grid(over: CGRect(x: 0, y: 0, width: 700, height: 1400), scale: 1)
        let y = tiles[0].core.maxY + 20
        let other = line("遗漏的一行", x: 20, y: y, in: tiles[0])!
        let recovered = Stitcher.join([(tiles[0], [other]), (tiles[1], [])])
        #expect(recovered.lines.map(\.text) == ["遗漏的一行"] && recovered.isCut)
        let primary = line("完整的一行", x: 20, y: y, in: tiles[1])!
        let normal = Stitcher.join([(tiles[0], [other]), (tiles[1], [primary])])
        #expect(normal.lines.map(\.text) == ["完整的一行"] && !normal.isCut)
    }
    @Test func 跨左右接缝的一行拼回一行() {
        let long = "the quick brown fox jumps over the lazy dog and keeps running until the end of this very long line of text"
        for x in stride(from: CGFloat(0), to: 60, by: 3) {
            let result = join([(long, x, 40)], width: 1160, height: 400)
            #expect(result.texts == [long] && !result.isCut, "\(x)")
        }
    }
    @Test func 跨三块的一行也拼回一行_中文之间不补空格() {
        let long = String(repeating: "识别长图时一行横跨好几块也要原样拼回来", count: 10)
        let result = join([(long, 0, 40)], width: 1960, height: 400)
        #expect(result.texts == [long] && !result.isCut)
    }
    @Test func 同时压在左右与上下接缝上也只有一行() {
        let long = "one line crossing the corner where four tiles meet and it must come back exactly one time in the result"
        for y in stride(from: CGFloat(600), to: 760, by: 5) {
            let result = join([(long, 0, y)], width: 1160, height: 1400)
            #expect(result.texts == [long] && !result.isCut, "\(y)")
        }
    }
    @Test func 拼成的行取较小的评分_行框取并集() {
        let tiles = Tile.grid(over: CGRect(x: 0, y: 0, width: 1160, height: 400), scale: 1), text = String(repeating: "word ", count: 20)
        let result = Stitcher.join([(tiles[0], [line(text, y: 40, in: tiles[0], confidence: 0.5)!]), (tiles[1], [line(text, y: 42, in: tiles[1], confidence: 1)!])])
        #expect(result.lines.count == 1 && result.lines[0].confidence == 0.5 && result.lines[0].frame == CGRect(x: 0, y: 40, width: 990, height: 22))
    }
    @Test func 拼不上的两段各自成行且要校对() {
        let tiles = Tile.grid(over: CGRect(x: 0, y: 0, width: 1160, height: 400), scale: 1), text = String(repeating: "word ", count: 20)
        // 对面读到了别的高度上。
        let result = Stitcher.join([(tiles[0], [line(text, y: 40, in: tiles[0])!]), (tiles[1], [line(text, y: 70, in: tiles[1])!])])
        #expect(result.lines.count == 2 && result.isCut)
        // 对面没有读出来。
        let lost = Stitcher.join([(tiles[0], [line(text, y: 40, in: tiles[0])!]), (tiles[1], [])])
        #expect(lost.lines.count == 1 && lost.isCut)
    }
    @Test func 一个词比重叠带还宽时不硬拼() {
        let tiles = Tile.grid(over: CGRect(x: 0, y: 0, width: 1160, height: 400), scale: 1)
        func torn(_ text: String, _ from: CGFloat, _ to: CGFloat) -> TileLine { TileLine([.init(text, frame: CGRect(x: from, y: 40, width: to - from, height: 20))], confidence: 1) }
        let result = Stitcher.join([(tiles[0], [torn("https://example.com/a/very/lo", 300, tiles[0].frame.maxX)]), (tiles[1], [torn("ple.com/a/very/long/path", tiles[1].frame.minX, 900)])])
        #expect(result.lines.count == 2 && result.isCut)
    }
    /// 压在接缝上的长词两块都认，而它前后的词各有一块完全看不到。
    @Test func 接缝上的长词两边都认也拼成一行_读法不同就要校对() {
        let tiles = Tile.grid(over: CGRect(x: 0, y: 0, width: 1160, height: 400), scale: 1), path = "/usr/local/share/toolkit/config.json"
        let text = "the log says that this path was absent \(path) please check it again before you retry"
        let left = line(text, x: 7, y: 40, in: tiles[0])!, right = line(text, x: 7, y: 40, in: tiles[1])!
        #expect(left.parts.last?.text == path && right.parts.first?.text == path)
        let result = Stitcher.join([(tiles[0], [left]), (tiles[1], [right])])
        #expect(result.lines.map(\.text) == [text] && !result.isCut)
        var other = right
        other.parts[0].text = "/usr/1ocal/share/toolkit/config.json"
        let unsure = Stitcher.join([(tiles[0], [left]), (tiles[1], [other])])
        #expect(unsure.lines.count == 2 && unsure.isCut)
    }
    @Test func 位置重合而文字不同的两行都留下_要校对() {
        let tiles = Tile.grid(over: CGRect(x: 0, y: 0, width: 700, height: 1400), scale: 1), y = tiles[0].core.maxY - 10
        let result = Stitcher.join([(tiles[0], [line("item 11", y: y, in: tiles[0])!]), (tiles[1], [line("item 1l", y: y, in: tiles[1])!])])
        #expect(Set(result.lines.map(\.text)) == ["item 11", "item 1l"] && result.isCut)
    }
}
