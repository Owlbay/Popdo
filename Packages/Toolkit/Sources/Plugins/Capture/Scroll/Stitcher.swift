import Contracts
import CoreMedia
import CoreVideo
import Foundation
import Words

/// 比对用的各个阈值。真机实测后只改这一处。
struct StitchTuning: Sendable {
    /// 重叠至少这么多行，也不少于滚动带的这个比例，取较大者。
    var minOverlap = 48, minOverlapShare = 0.15
    /// 重叠的行里，签名相等的至少占这个比例：容得下光标闪烁，容不下整块动画。
    var minMatch = 0.98
    /// 紧挨接缝的这几行必须一行不差：底栏比第一次认出的更高时，差错正好都在这里，占比却可能很小。
    var joinRows = 8
    /// 签名在一帧里出现不超过这么多次才算「有内容」，这样的行至少要对上 `minMarks` 行。
    var maxRepeats = 3, minMarks = 8
    /// 两个位移相差不超过这么多行时算同一个。
    var shiftSlack = 2
    /// 签名不看两侧：左右各去掉这个比例，右边至少去掉滚动条的宽度（点）。
    var sideTrim = 0.05, scrollerWidth = 24.0
}

/// 画面停稳后的一帧，32BGRA。
/// `@unchecked`：像素缓冲交进来之后谁也不再写。
struct ScrollFrame: @unchecked Sendable {
    let buffer: CVPixelBuffer
    /// 会话时间，用来认出迟到的帧。
    let time: CMTime
    /// 横向时按列读取，仍用同一套行匹配、固定栏判定和分块。
    var horizontal = false
    var width: Int { horizontal ? CVPixelBufferGetHeight(buffer) : CVPixelBufferGetWidth(buffer) }
    var height: Int { horizontal ? CVPixelBufferGetWidth(buffer) : CVPixelBufferGetHeight(buffer) }

    /// 从上到下逐行给出像素。
    func readRows(_ rows: Range<Int>, _ body: (Int, UnsafeRawPointer) -> Void) throws(ActionError) {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA, CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess
        else { throw Missed.badFormat.error }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw Missed.unreadable.error }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        if horizontal {
            let pixels = base.assumingMemoryBound(to: UInt32.self)
            var column = [UInt32](repeating: 0, count: width)
            for x in rows {
                for y in 0..<width { column[y] = pixels[y * (stride / 4) + x] }
                column.withUnsafeBytes { body(x, $0.baseAddress!) }
            }
        } else {
            for row in rows { body(row, UnsafeRawPointer(base) + row * stride) }
        }
    }
}

/// 一帧每行一个签名：亮度量化到 32 级再求哈希。之后的比对只看它，不再碰像素。
struct FramePrint: Sendable, Equatable {
    /// 最低一位记着这一行是不是单色。
    let rows: [UInt64]
    static func isPlain(_ row: UInt64) -> Bool { row & 1 == 1 }

    init(rows: [UInt64]) { self.rows = rows }
    init(_ frame: ScrollFrame, scale: CGFloat, tuning: StitchTuning = .init()) throws(ActionError) {
        let width = frame.width, side = Int(Double(width) * tuning.sideTrim)
        let right = width - max(side, Int(tuning.scrollerWidth * scale))
        let columns = side < right ? side..<right : 0..<width
        var rows: [UInt64] = []
        rows.reserveCapacity(frame.height)
        try frame.readRows(0..<frame.height) { _, bytes in
            let pixels = bytes.assumingMemoryBound(to: UInt32.self)
            func level(_ pixel: UInt32) -> UInt64 { UInt64((pixel & 0xFF) * 29 + (pixel >> 8 & 0xFF) * 150 + (pixel >> 16 & 0xFF) * 77) >> 11 }
            let first = level(pixels[columns.lowerBound])
            var hash: UInt64 = 0xCBF2_9CE4_8422_2325, isPlain = true
            for column in columns {
                let next = level(pixels[column])
                if next != first { isPlain = false }
                hash = (hash ^ next) &* 0x100_0000_01B3
            }
            rows.append(hash & ~1 | (isPlain ? 1 : 0))
        }
        self.rows = rows
    }
}

/// 拼接的全部规则，只认行签名：新帧相对上一次接受的帧滚了多少、有没有歧义、哪几行接到成图末尾。
/// 不确定就不接（SCR-04），已经接上的不受影响。
struct Stitcher: Sendable {
    /// 不动的顶栏与底栏各有几行。顶栏只随首帧进成图一次；底栏不进正文，完成时把末帧的接在最后。
    struct Bars: Equatable, Sendable { var top = 0, bottom = 0 }
    struct Growth: Equatable, Sendable {
        /// 先从正文末尾去掉几行。只有第一次追加不为 0：首帧是整帧进来的，这时才知道哪些是底栏。
        let trim: Int
        /// 新帧里要接上的行、底栏所在的行。
        let rows: Range<Int>, footer: Range<Int>
        fileprivate let bars: Bars
    }
    enum Verdict: Equatable, Sendable {
        case grew(Growth)
        case unchanged
        /// 往回滚了，这些内容已经在成图里。
        case backward
        /// 找不到足够的重叠：滚得太快，或画面里有别的在动。
        case lost
        /// 有几个同样对得上的位置。
        case repeated
        /// 接上就超过总长上限。
        case limit
    }

    private struct State { let base: FramePrint, bars: Bars?, body: Int, seam: Int? }
    /// 每接受一帧添一份，撤回就是去掉最后一份。
    private var states: [State]
    /// 屏幕上最近看过的一帧，不论当时判成什么。
    private var seen: FramePrint
    /// 撤回时屏幕上的那一帧。画面还停在那里时，光标一闪不该把撤掉的又接回来；离开过再回来就照常接。
    private var undone: FramePrint?
    private let tuning: StitchTuning, maxHeight: Int
    private var now: State { states[states.count - 1] }

    init(first: FramePrint, maxHeight: Int = ScrollLimits.maxHeight, tuning: StitchTuning = .init()) {
        states = [State(base: first, bars: nil, body: first.rows.count, seam: nil)]
        seen = first
        self.maxHeight = maxHeight; self.tuning = tuning
    }
    /// 成图现在的总高，含底栏。
    var height: Int { now.body + (now.bars?.bottom ?? 0) }
    /// 各接缝在成图里的行号，由上到下。
    var seams: [Int] { states.compactMap(\.seam) }
    var canUndo: Bool { states.count > 1 }

    mutating func judge(_ frame: FramePrint) -> Verdict {
        seen = frame
        if let undone, isStill(frame, undone, now.bars) { return .unchanged }
        undone = nil
        switch shift(of: frame, from: now.base, now.bars) {
        case .shifted(0, _): return .unchanged
        case .shifted(let rows, _) where rows < 0: return .backward
        case .shifted(let rows, let bars):
            let trim = now.bars == nil ? bars.bottom : 0, end = frame.rows.count - bars.bottom
            guard now.body - trim + rows + bars.bottom <= maxHeight else { return .limit }
            return .grew(Growth(trim: trim, rows: end - rows..<end, footer: end..<frame.rows.count, bars: bars))
        case .several: return .repeated
        case .none:
            // 往回滚过了头，与上一次接受的帧已经没有重叠，但还认得更早的：不能叫人继续往回滚。
            let bottom = now.bars?.bottom ?? 0
            let isAbove = states.dropLast().reversed().contains {
                guard case .shifted(let rows, _) = shift(of: frame, from: $0.base, now.bars) else { return false }
                return $0.body - ($0.bars == nil ? bottom : 0) + rows < now.body
            }
            return isAbove ? .backward : isMonotonous(frame) ? .repeated : .lost
        }
    }
    /// 像素真的接好之后才调用，成图与这里的记录因此不会对不上。
    mutating func commit(_ growth: Growth, _ frame: FramePrint) {
        let start = now.body - growth.trim
        states.append(State(base: frame, bars: growth.bars, body: start + growth.rows.count, seam: start))
    }
    @discardableResult mutating func undo() -> Bool {
        guard canUndo else { return false }
        states.removeLast()
        undone = seen
        return true
    }

    // MARK: 比对

    private enum Shift { case shifted(Int, Bars), several, none }

    /// 新帧第 `i` 行与旧帧第 `i + 位移` 行是同一行内容。
    private func shift(of frame: FramePrint, from base: FramePrint, _ known: Bars?) -> Shift {
        let new = frame.rows, old = base.rows, count = new.count
        guard count == old.count else { return .none }
        if new == old { return .shifted(0, known ?? Bars()) }
        // 认多了不要紧：多认的行首帧里有顶上的，末帧里有底下的，照样一行不漏。
        let bars = known ?? Bars(top: zip(new, old).prefix { $0 == $1 }.count, bottom: zip(new.reversed(), old.reversed()).prefix { $0 == $1 }.count)
        let band = bars.top..<max(bars.top, count - bars.bottom)

        var repeats: [UInt64: Int] = [:], places: [UInt64: [Int]] = [:], votes: [Int: Int] = [:]
        for row in band { repeats[new[row], default: 0] += 1 }
        for row in band { if let times = repeats[old[row]], times <= tuning.maxRepeats { places[old[row], default: []].append(row) } }
        for row in band { for place in places[new[row]] ?? [] { votes[place - row, default: 0] += 1 } }
        if let best = votes.filter({ $0.value >= tuning.minMarks && agrees(new, old, band, $0.key) }).max(by: { ($0.value, -abs($0.key)) < ($1.value, -abs($1.key)) })?.key {
            // 整帧也比一遍：内容重复时顶上几行碰巧相同，会被当成顶栏，真正的位移就落在滚动带外。真有顶栏时它自己总是没动，所以不看 0。
            let isRepeated = [band, 0..<count].contains { area in
                (-area.count...area.count).contains { abs($0 - best) > tuning.shiftSlack && ($0 != 0 || area == band) && isPlausible(new, old, area, $0) }
            }
            if isRepeated { return .several }
            // 有没有歧义定了才看接缝：先看的话，接缝处光标一闪就会排除真正的位移，留下差一个周期的那个。
            return best <= 0 || overlap(band, best).suffix(tuning.joinRows).allSatisfy { new[$0] == old[$0 + best] } ? .shifted(best, bars) : .none
        }
        return isStill(frame, base, known) ? .shifted(0, bars) : .none
    }
    /// 没有滚动，至多一小块在变，如光标或进度条。
    private func isStill(_ frame: FramePrint, _ base: FramePrint, _ known: Bars?) -> Bool {
        let count = frame.rows.count, top = known?.top ?? 0
        guard count == base.rows.count else { return false }
        let area = top..<max(top, count - (known?.bottom ?? 0))
        return misses(frame.rows, base.rows, area, 0, allowed(area.count)) <= allowed(area.count)
    }
    /// 滚了 `shift` 行之后两帧都有的行，按新帧的行号。
    private func overlap(_ band: Range<Int>, _ shift: Int) -> Range<Int> {
        let start = max(band.lowerBound, band.lowerBound - shift)
        return start..<max(start, min(band.upperBound, band.upperBound - shift))
    }
    /// 重叠够长，且差错在允许之内；不给 `limit` 就按重叠的行数算。
    private func agrees(_ new: [UInt64], _ old: [UInt64], _ band: Range<Int>, _ shift: Int, allowing limit: Int? = nil) -> Bool {
        let rows = overlap(band, shift), limit = limit ?? allowed(rows.count)
        guard rows.count >= max(tuning.minOverlap, Int((Double(band.count) * tuning.minOverlapShare).rounded(.up))) else { return false }
        return misses(new, old, rows, shift, limit) <= limit
    }
    /// 会不会其实是滚了这么多。比选中的那个放得宽：重复的卡片里没有独特的行，投不出票；重叠短时一个光标就超过 2%。
    /// 只要求对上的行里有几种不同的内容，大片空白因此不算。
    private func isPlausible(_ new: [UInt64], _ old: [UInt64], _ area: Range<Int>, _ shift: Int) -> Bool {
        guard agrees(new, old, area, shift, allowing: allowed(area.count)) else { return false }
        let rows = overlap(area, shift)
        var kinds: Set<UInt64> = []
        for row in rows where new[row] == old[row + shift] && (row == rows.lowerBound || new[row] != new[row - 1]) {
            kinds.insert(new[row])
            if kinds.count >= tuning.minMarks { return true }
        }
        return false
    }
    private func allowed(_ rows: Int) -> Int { Int(Double(rows) * (1 - tuning.minMatch)) }
    /// 超过 `limit` 就不再往下数。
    private func misses(_ new: [UInt64], _ old: [UInt64], _ rows: Range<Int>, _ shift: Int, _ limit: Int) -> Int {
        var misses = 0
        for row in rows where new[row] != old[row + shift] { misses += 1; if misses > limit { break } }
        return misses
    }
    /// 有花纹，却几乎没有哪一行是独特的：短行重复的列表，怎么比都没有依据。
    private func isMonotonous(_ frame: FramePrint) -> Bool {
        let bars = now.bars ?? Bars(), band = frame.rows[bars.top..<frame.rows.count - bars.bottom].filter { !FramePrint.isPlain($0) }
        let repeats = Dictionary(band.map { ($0, 1) }, uniquingKeysWith: +)
        return band.count >= tuning.minMarks && band.count { repeats[$0]! <= tuning.maxRepeats } < tuning.minMarks
    }
}

/// 长度与分块的上限。
enum ScrollLimits {
    /// 单张上限，超过就分段保存（SCR-05）。
    static let maxPart = 16384
    /// 总长上限。内存占用与长度无关，这个数只受磁盘与保存耗时约束，待实测后改。
    static let maxHeight = 65536
    static let maxChunkRows = 2048, maxChunkBytes = 24 << 20

    /// 一个分块几行：同时在处理的两块合计不超过 48 MiB，在 LIT-03 的 64 MiB 之内。
    static func chunkRows(width: Int) -> Int { max(1, min(maxChunkRows, maxChunkBytes / (width * 4))) }
    /// 保存时分成几张，各张高度最多差一行。
    static func parts(of height: Int) -> [Range<Int>] {
        guard height > 0 else { return [] }
        let count = (height + maxPart - 1) / maxPart
        return (0..<count).map { height * $0 / count..<height * ($0 + 1) / count }
    }
}
