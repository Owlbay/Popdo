import CoreGraphics

/// 大图切成的一块。整张大图交给系统会悄悄漏行，所以超过一块就必须切。
public struct Tile: Sendable, Equatable {
    public let column: Int, row: Int
    /// 交给引擎的范围，图内像素。
    public let frame: CGRect
    /// 只对中心落在这里的字负责。各块的核心区拼起来恰好是整张图，以重叠带的中线为界。
    public let core: CGRect

    /// 一块的边长：768 点，夹在 768 与 1536 像素之间。
    public static func edge(scale: CGFloat) -> Int { Int(min(max(768 * scale, 768), 1536).rounded()) }
    /// 相邻两块重叠边长的四分之一；最后一列、一行贴齐边缘，所以每块都不超过边长。
    public static func grid(over area: CGRect, scale: CGFloat) -> [Tile] {
        let edge = edge(scale: scale), columns = spans(Int(area.width), edge), rows = spans(Int(area.height), edge)
        return rows.enumerated().flatMap { row, y in
            columns.enumerated().map { column, x in
                Tile(column: column, row: row,
                     frame: CGRect(x: x.frame.lowerBound, y: y.frame.lowerBound, width: x.frame.count, height: y.frame.count).offsetBy(dx: area.minX, dy: area.minY),
                     core: CGRect(x: x.core.lowerBound, y: y.core.lowerBound, width: x.core.count, height: y.core.count).offsetBy(dx: area.minX, dy: area.minY))
            }
        }
    }
    private static func spans(_ length: Int, _ edge: Int) -> [(frame: Range<Int>, core: Range<Int>)] {
        guard length > edge else { return [(0..<length, 0..<length)] }
        let step = edge - edge / 4
        let starts = Array(stride(from: 0, to: length - edge, by: step)) + [length - edge]
        return starts.indices.map { i in
            let from = i == 0 ? 0 : (starts[i] + starts[i - 1] + edge) / 2, to = i == starts.count - 1 ? length : (starts[i + 1] + starts[i] + edge) / 2
            return (starts[i]..<starts[i] + edge, from..<to)
        }
    }
}

/// 一块里认出的一行。位置都已换成整张图的像素。
public struct TileLine: Sendable, Equatable {
    /// 一个词；中日韩文字是一个字。
    public struct Part: Sendable, Equatable {
        /// 与前一个词之间原有的空白。
        public var space: String
        public var text: String, frame: CGRect
        public init(_ text: String, space: String = "", frame: CGRect) { self.text = text; self.space = space; self.frame = frame }
    }
    public var parts: [Part], confidence: Double?
    public init(_ parts: [Part], confidence: Double?) { self.parts = parts; self.confidence = confidence }

    /// 把一行切成词或字，连同它前面的空白。
    public static func words(of text: String) -> [(space: String, range: Range<String.Index>)] {
        var words: [(space: String, range: Range<String.Index>)] = [], space = "", start: String.Index?
        func close(at end: String.Index) { if let from = start { words.append((space, from..<end)); space = ""; start = nil } }
        for index in text.indices {
            let character = text[index]
            if character.isWhitespace { close(at: index); space.append(character) }
            else if character.isCJK { close(at: index); start = index; close(at: text.index(after: index)) }
            else if start == nil { start = index }
        }
        close(at: text.endIndex)
        return words
    }
}

/// 把各块的结果拼回整张图。
public enum Stitcher {
    /// - Returns: 按各块的次序，还没有排阅读顺序；`isCut` 即有一行跨着接缝却没拼上。
    public static func join(_ results: [(tile: Tile, lines: [TileLine])]) -> (lines: [OcrLine], isCut: Bool) {
        var pieces: [Piece] = [], spare: [Piece] = [], isCut = false
        for (tile, lines) in results {
            for line in lines {
                if let piece = Piece(line, in: tile) { pieces.append(piece); continue }
                // 只在重叠带里看到的整行先留作备用，不收紧贴裁剪边缘的残字。
                let full = Tile(column: tile.column, row: tile.row, frame: tile.frame, core: tile.frame)
                if let extra = Piece(line, in: full), tile.frame.insetBy(dx: 2, dy: 2).contains(extra.frame) { spare.append(extra) }
            }
        }
        // 从左往右接：接上的那一行右端移到后一列，还能再往右接。
        for column in 0..<(results.map(\.tile.column).max() ?? 0) {
            var rights = pieces.filter { $0.first == column + 1 }
            var joined: [Piece] = []
            for piece in pieces where piece.first <= column {
                guard piece.last == column else { joined.append(piece); continue }
                let at = rights.indices.filter { piece.continues(into: rights[$0]) }.max { piece.overlap(rights[$0]) < piece.overlap(rights[$1]) }
                if let at, let whole = piece.joined(with: rights[at]) { rights.remove(at: at); joined.append(whole); continue }
                // 找到了对面却接不上：那一端算没读全。只看两端缺不缺词看不出来，接缝上的词可能两边都读到了。
                var piece = piece
                if at != nil { piece.isTornRight = true }
                joined.append(piece)
            }
            pieces = joined + rights + pieces.filter { $0.first > column + 1 }
        }
        // 边界两侧都认了同一行：位置重合过半又同文才是同一行，同文而不同位置的一定都留下（OCR-04）。
        pieces.sort { $0.frame.minY < $1.frame.minY }
        var isDropped = Array(repeating: false, count: pieces.count)
        for i in pieces.indices where !isDropped[i] {
            for j in pieces.indices[(i + 1)...] where !isDropped[j] {
                if pieces[j].frame.minY >= pieces[i].frame.maxY { break }
                guard pieces[i].tiles.isDisjoint(with: pieces[j].tiles), overlaps(pieces[i].frame, pieces[j].frame) else { continue }
                if pieces[i].text == pieces[j].text { isDropped[j] = true; pieces[i].absorb(pieces[j]) }
                // 上下相邻的两块都认了这一行，其中一份没找到左右接的那段：留接好的。
                else if pieces[j].isOpen, pieces[i].text.contains(pieces[j].text) { isDropped[j] = true }
                else if pieces[i].isOpen, pieces[j].text.contains(pieces[i].text) { isDropped[i] = true; break }
                else { isCut = true }
            }
        }
        var kept = zip(pieces, isDropped).filter { !$1 }.map(\.0)
        // 负责这行的块完全没认出来才补。已有文字时沿用原结果，不把两个不同读法都塞进正文。
        for extra in spare where !kept.contains(where: { $0.frame.intersects(extra.frame) }) {
            kept.append(extra)
            isCut = true
        }
        isCut = isCut || kept.contains(where: \.isOpen)
        return (kept.enumerated().map { OcrLine(id: $0, $1.text, confidence: $1.confidence, frame: $1.frame) }, isCut)
    }
    static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        let common = a.intersection(b)
        return !common.isNull && common.width * common.height > min(a.width * a.height, b.width * b.height) / 2
    }

    /// 一行里归某一块负责的那一段，接上之后横跨几块。
    private struct Piece {
        var parts: [TileLine.Part], confidence: Double?, frame: CGRect
        var first: Int, last: Int, tiles: Set<[Int]>
        /// 紧挨着、但归隔壁负责的那个词的位置。
        var before: CGRect?, after: TileLine.Part?
        /// 这一端的词伸出了块外，读到的只是半截。
        var isTornLeft: Bool, isTornRight: Bool
        var opensLeft: Bool { before != nil || isTornLeft }
        var opensRight: Bool { after != nil || isTornRight }
        var isOpen: Bool { opensLeft || opensRight }
        var text: String { parts.enumerated().map { $0 == 0 ? $1.text : $1.space + $1.text }.joined() }

        init?(_ line: TileLine, in tile: Tile) {
            // 两块量出的位置会差一两个像素，正好压在边界上的词可能两边都不认。留一点余量，两边都认的再去重。
            let whole = line.parts.reduce(CGRect.null) { $0.union($1.frame) }, slack = whole.height / 4
            func isInside(_ value: CGFloat, _ from: CGFloat, _ to: CGFloat) -> Bool { value >= from - slack && value <= to + slack }
            guard isInside(whole.midY, tile.core.minY, tile.core.maxY),
                  let from = line.parts.firstIndex(where: { isInside($0.frame.midX, tile.core.minX, tile.core.maxX) }),
                  let to = line.parts.lastIndex(where: { isInside($0.frame.midX, tile.core.minX, tile.core.maxX) }) else { return nil }
            parts = Array(line.parts[from...to]); confidence = line.confidence
            frame = parts.reduce(.null) { $0.union($1.frame) }
            first = tile.column; last = tile.column; tiles = [[tile.column, tile.row]]
            before = from > 0 ? line.parts[from - 1].frame : nil
            after = to < line.parts.count - 1 ? line.parts[to + 1] : nil
            isTornLeft = tile.core.minX > tile.frame.minX && frame.minX <= tile.frame.minX + 2
            isTornRight = tile.core.maxX < tile.frame.maxX && frame.maxX >= tile.frame.maxX - 2
        }
        /// 同一行里两块各认的一个词是不是同一个。只比左右：很窄的词再算上下的偏差就够不到一半了。
        static func isSame(_ a: CGRect, _ b: CGRect) -> Bool { min(a.maxX, b.maxX) - max(a.minX, b.minX) > min(a.width, b.width) / 2 }
        func overlap(_ other: Piece) -> CGFloat { min(frame.maxY, other.frame.maxY) - max(frame.minY, other.frame.minY) }
        /// 是不是同一行的左右两段：两边都断在这条边界上，一边看到的下一个词就是对面的第一个，或两段叠着（都认了接缝上的那个词）。
        func continues(into other: Piece) -> Bool {
            guard overlap(other) * 2 >= min(frame.height, other.frame.height) else { return false }
            return opensRight && other.opensLeft || after.map { Self.isSame($0.frame, other.parts[0].frame) } == true || other.before.map { Self.isSame($0, parts[parts.count - 1].frame) } == true
                || frame.maxX - other.frame.minX > min(frame.height, other.frame.height) / 4
        }
        /// nil 即接不上：有一端只读到半截，或重叠处两边读得不一样，都不猜。
        func joined(with other: Piece) -> Piece? {
            guard !isTornRight, !other.isTornLeft else { return nil }
            var rest = other.parts[...], whole = self
            while let next = rest.first, let same = parts.last(where: { Self.isSame($0.frame, next.frame) }) {
                guard same.text == next.text else { return nil }
                rest.removeFirst()
            }
            if var next = rest.first {
                // 还叠着却不是同一个词：一个很长的词两边各读到一截。
                if frame.maxX - next.frame.minX > max(frame.height, other.frame.height) / 2 { return nil }
                // 接口两边的词总有一块是连着读的，那一块知道中间有没有空格；都没有才看间隙。
                if let after, rest.count == other.parts.count { next.space = after.space }
                else if other.before == nil, rest.count == other.parts.count { next.space = next.frame.minX - frame.maxX > max(frame.height, other.frame.height) / 4 ? " " : "" }
                whole.parts += [next] + rest.dropFirst()
            }
            whole.confidence = confidence.flatMap { mine in other.confidence.map { min(mine, $0) } }
            whole.frame = frame.union(other.frame)
            whole.last = other.last; whole.after = other.after; whole.isTornRight = other.isTornRight
            whole.tiles.formUnion(other.tiles)
            return whole
        }
        /// 同一行的另一份：哪一端接好了就算接好了。
        mutating func absorb(_ other: Piece) {
            if !other.opensLeft { before = nil; isTornLeft = false }
            if !other.opensRight { after = nil; isTornRight = false }
        }
    }
}
