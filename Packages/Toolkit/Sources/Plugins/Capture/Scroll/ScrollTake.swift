import Contracts
import CoreGraphics
import CoreMedia
import Foundation
import Words

/// 一次长截图：停稳的帧进来，确认过的行接进成图。规则归 `Stitcher`，像素归 `ChunkStore`，这里让两边始终一致。
///
/// 用法：每有一帧停稳就 `accept`，按答复换提示；完成时 `finish()`，放弃时 `discard()`。二者之后都不能再用。
actor ScrollTake {
    enum Outcome: Equatable, Sendable {
        case grew, unchanged, backward, lost, repeated, limit
        /// 前一帧还在接（多半在等分块编码）。这一帧先留着，由正在进行的那次 `accept` 接着处理。
        case busy
        /// 分块没存成，多半是磁盘满了。成图停在上一条接缝，这一帧留着等 `retry()`。
        case stuck(ActionError)
    }
    /// 与 `stitcher` 的每一步对应：那时的分块与待接底栏。
    private struct Step { let pieces: [ChunkStore.Piece], footer: Footer? }

    private let format: PageFormat, limits: (height: Int, tuning: StitchTuning), store: ChunkStore, folder: Hold
    private var stitcher: Stitcher?, steps: [Step] = []
    private var held: ScrollFrame?, latest = CMTime.negativeInfinity
    private var isWorking = false {
        didSet { if !isWorking { let ready = waiters; waiters = []; ready.forEach { $0.resume() } } }
    }
    private var isEnded = false, waiters: [CheckedContinuation<Void, Never>] = []
    /// 成图已经交出去，占用从此归它。
    private var isHandedOver = false
    private var closing: Task<Void, Never>?

    /// - Parameter root: 组件的缓存目录；本次的分块放在其中单独一个文件夹里，用完整个删掉。
    /// - Parameter job: 调用方以 `.longCapture` 开的那件工作，由调用方结束。
    init(format: PageFormat, root: URL, owner: Owner, workload: any Workload, job: any WorkJob,
         maxHeight: Int = ScrollLimits.maxHeight, chunkRows: Int? = nil, tuning: StitchTuning = .init(), write: @escaping ChunkStore.Write = ChunkStore.png) throws(ActionError) {
        try owner.checkActive()
        let url = root.appending(path: UUID().uuidString)
        do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) } catch { throw .failed(.file, tr("无法创建临时文件夹")) }
        self.format = format; limits = (maxHeight, tuning)
        folder = owner.ledger.hold(label: tr("长截图暂存"), for: owner) {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
        store = ChunkStore(format: format, folder: url, owner: owner, workload: workload, job: job, chunkRows: chunkRows, write: write)
    }

    /// 成图现在的高度，与各接缝的行号。
    var progress: (height: Int, seams: [Int]) { (stitcher?.height ?? 0, stitcher?.seams ?? []) }
    var canUndo: Bool { stitcher?.canUndo ?? false }

    /// 第一帧整帧进成图，之后各帧只接新出现的行。等分块编码时可能要一会儿才返回。
    func accept(_ frame: ScrollFrame) async throws(ActionError) -> Outcome {
        guard !isEnded else { throw .stale }
        var frame = frame
        frame.horizontal = format.horizontal
        held = frame
        guard !isWorking else { return .busy }
        isWorking = true
        defer { isWorking = false }
        var outcome = Outcome.unchanged
        while let next = held {
            held = nil
            outcome = try await take(next)
            if case .stuck = outcome { held = held ?? next; break }
        }
        return outcome
    }
    private func take(_ frame: ScrollFrame) async throws(ActionError) -> Outcome {
        if let failure = await store.failure {
            guard case .failed = failure else { throw failure }   // 停用、放弃不是存不下
            // 只让它记住屏幕上是哪一帧：此时撤回，才认得出画面还停在原处。
            if let print = try? FramePrint(frame, scale: format.scale, tuning: limits.tuning) { _ = stitcher?.judge(print) }
            return .stuck(failure)
        }
        guard frame.time >= latest else { return .unchanged }
        guard frame.width == format.width, stitcher == nil || frame.height == steps[0].pieces.reduce(0, { $0 + $1.rows }) else { throw .stale }
        let print = try FramePrint(frame, scale: format.scale, tuning: limits.tuning)
        do throws(ActionError) {
            if let verdict = stitcher?.judge(print) {
                switch verdict {
                case .unchanged: return .unchanged
                case .backward: return .backward
                case .lost: return .lost
                case .repeated: return .repeated
                case .limit: return .limit
                case .grew(let growth):
                    let footer = try Footer(frame, growth.footer, format: format, last: steps.last?.footer)
                    try await store.append(frame, growth.rows, trimming: growth.trim)
                    stitcher?.commit(growth, print)
                    steps.append(Step(pieces: await store.pieces, footer: footer))
                }
            } else {
                try await store.append(frame, 0..<frame.height)
                stitcher = Stitcher(first: print, maxHeight: limits.height, tuning: limits.tuning)
                steps = [Step(pieces: await store.pieces, footer: nil)]
            }
        } catch {
            if case .failed = error { return .stuck(error) }
            throw error
        }
        latest = frame.time
        return .grew
    }
    /// 用户按了「重试」：先把没存成的分块存好，再接上停在那里的那一帧。
    func retry() async throws(ActionError) -> Outcome {
        guard !isEnded else { throw .stale }
        guard !isWorking else { return .busy }
        isWorking = true
        await store.retry()
        isWorking = false
        if let held { return try await accept(held) }
        return await store.failure.map(Outcome.stuck) ?? .unchanged
    }
    /// 撤回末段。不用重新采集：比对的依据也退回上一帧。正在接时等它接完再撤，不能当没按过；没什么可撤时返回 false。
    func undo() async -> Bool {
        while isWorking { await withCheckedContinuation { waiters.append($0) } }
        guard !isEnded, stitcher?.undo() == true else { return false }
        isWorking = true
        defer { isWorking = false }
        steps.removeLast()
        held = nil
        await store.restore(steps[steps.count - 1].pieces)
        return true
    }
    /// 撤回的那一会儿又停稳了一帧时，`accept` 只把它留下就返回了；撤完由这里接上。没有就答 `.busy`。
    func resume() async throws(ActionError) -> Outcome {
        guard let held, !isWorking else { return .busy }
        return try await accept(held)
    }

    /// 拼到现在的成图里的 `rows` 缩成这么宽，供侧边预览使用。接缝以上的行不会再变，不必每次整张重画：
    /// 接上之后从新增的第一条接缝画到 `progress.height`，撤回之后从去掉的那条画起。`rows` 已经超出成图时抛 `.stale`。
    func thumbnail(_ rows: Range<Int>, width: Int) throws(ActionError) -> CGImage {
        guard !isEnded, let stitcher, let step = steps.last, !rows.isEmpty, rows.lowerBound >= 0, rows.upperBound <= stitcher.height else { throw .stale }
        // 只借来画图，不 `release()`：分块与文件夹仍归这里。
        return try LongPicture(format: format, pieces: step.pieces, footer: step.footer, seams: [], folder: folder).thumbnail(rows, width: width)
    }

    /// 交出成图。先等正在进行的 `accept` 返回再调用；一帧都没有时抛错，途中被放弃抛 `.cancelled`。
    func finish() async throws(ActionError) -> LongPicture {
        guard !isEnded else { throw .stale }
        guard !isWorking else { throw .busy(nil, nil) }
        guard let stitcher, let footer = steps.last.map(\.footer) else { throw Missed.nothing.error }
        isEnded = true; held = nil
        let pieces = await store.finish()
        if let closing { await closing.value; throw .cancelled }
        isHandedOver = true
        return LongPicture(format: format, pieces: pieces, footer: footer, seams: stitcher.seams, folder: folder)
    }
    /// 放弃，返回时内存与临时文件都已清掉。可在任何时候调用、重复调用；正在进行的 `accept`、`finish` 会抛 `.cancelled`。
    /// 成图已经交出去之后什么也不做，由 `LongPicture.release()` 清。
    func discard() async {
        guard !isHandedOver else { return }
        isEnded = true; held = nil; stitcher = nil; steps = []
        let closing = closing ?? Task { [store, folder] in
            await store.close()
            folder.release()
        }
        self.closing = closing
        await closing.value
    }
}

/// 某一帧的底栏。每条接缝都要留一份供撤回，所以压缩着放；与上一份相同就共用。
struct Footer: Equatable, Sendable {
    let rows: Int, format: PageFormat
    private let packed: Data
    static func == (a: Footer, b: Footer) -> Bool { a.rows == b.rows && a.packed == b.packed }

    init?(_ frame: ScrollFrame, _ rows: Range<Int>, format: PageFormat, last: Footer? = nil) throws(ActionError) {
        guard !rows.isEmpty else { return nil }
        var raw = Data(capacity: format.bytes(rows.count))
        try frame.readRows(rows) { _, bytes in raw.append(bytes.assumingMemoryBound(to: UInt8.self), count: format.bytes(1)) }
        guard let packed = try? (raw as NSData).compressed(using: .lz4) as Data else { throw .failed(.image, tr("内存不足")) }
        self.rows = rows.count; self.format = format
        self.packed = packed == last?.packed ? last!.packed : packed
    }
    func image() throws(ActionError) -> CGImage {
        guard let raw = try? (packed as NSData).decompressed(using: .lz4), let provider = CGDataProvider(data: raw),
              let image = CGImage(width: format.width, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: format.bytes(1), space: format.space,
                                  bitmapInfo: CGBitmapInfo(rawValue: PageFormat.bitmap), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw .failed(.image, tr("图像合成失败")) }
        return image
    }
}

/// 拼好的长图。像素多半在磁盘上，画哪几行才读哪几块，长度因此不影响内存。用完 `release()`，临时文件随之删掉。
/// 画图与取图都会解码，放在后台做。
final class LongPicture: Sendable {
    let format: PageFormat, height: Int
    /// 各接缝的行号，由上到下。
    let seams: [Int]
    var width: Int { format.width }
    /// 保存时分成的几张。只有一张时才能编辑、钉住、OCR、复制。
    var parts: [Range<Int>] { ScrollLimits.parts(of: height) }

    private struct Block { let rows: Range<Int>; let chunk: Chunk? }
    private let blocks: [Block], footer: Footer?, folder: Hold

    init(format: PageFormat, pieces: [ChunkStore.Piece], footer: Footer?, seams: [Int], folder: Hold) {
        var blocks: [Block] = [], end = 0
        for piece in pieces { blocks.append(Block(rows: end..<end + piece.rows, chunk: piece.chunk)); end += piece.rows }
        if let footer { blocks.append(Block(rows: end..<end + footer.rows, chunk: nil)); end += footer.rows }
        self.format = format; self.blocks = blocks; self.footer = footer; self.seams = seams; self.folder = folder
        height = end
    }
    /// 把 `rows` 画进 `area`。坐标系左上为原点，`area` 的宽高要是整数，否则分块之间会露出细线。
    func draw(_ rows: Range<Int>, in context: CGContext, area: CGRect) throws(ActionError) {
        let ratio = area.height / CGFloat(rows.count)
        func edge(_ row: Int) -> CGFloat { area.minY + (CGFloat(row - rows.lowerBound) * ratio).rounded() }
        for block in blocks {
            let part = block.rows.clamped(to: rows)
            let rect = CGRect(x: area.minX, y: edge(part.lowerBound), width: area.width, height: edge(part.upperBound) - edge(part.lowerBound))
            guard !part.isEmpty, rect.height > 0 else { continue }
            let own = part.lowerBound - block.rows.lowerBound..<part.upperBound - block.rows.lowerBound
            try autoreleasepool { () throws(ActionError) in
                if let chunk = block.chunk { context.drawTopLeft(try chunk.image(own), in: rect) }
                else if let whole = try footer?.image(), let image = whole.cropping(to: CGRect(x: 0, y: own.lowerBound, width: width, height: own.count)) { context.drawTopLeft(image, in: rect) }
            }
        }
    }
    /// 整张缩成这么宽，供概览栏使用。
    func thumbnail(width: Int) throws(ActionError) -> CGImage { try thumbnail(0..<height, width: width) }
    func thumbnail(_ rows: Range<Int>, width: Int) throws(ActionError) -> CGImage {
        let size = (width: max(1, width), height: max(1, Int((Double(rows.count) * Double(width) / Double(self.width)).rounded())))
        guard let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0, space: format.space, bitmapInfo: PageFormat.bitmap)
        else { throw .failed(.image, tr("内存不足")) }
        context.translateBy(x: 0, y: CGFloat(size.height)); context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        try draw(rows, in: context, area: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        guard let image = context.makeImage() else { throw .failed(.image, tr("图像合成失败")) }
        return image
    }
    /// 内部总是逐行拼接。横向成图在输出时转置，PNG 仍按条带写，不分配整张位图。
    func drawOutput(_ part: Range<Int>, lines: Range<Int>, in context: CGContext) throws(ActionError) {
        context.saveGState()
        defer { context.restoreGState() }
        if format.horizontal {
            context.concatenate(CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: -CGFloat(lines.lowerBound)))
            try draw(part, in: context, area: CGRect(x: 0, y: 0, width: width, height: part.count))
        } else {
            let start = part.lowerBound + lines.lowerBound
            try draw(start..<start + lines.count, in: context, area: CGRect(x: 0, y: 0, width: width, height: lines.count))
        }
    }

    /// 其中一张，供复制、交接与保存。它是独立的副本，不依赖临时文件。
    func image(_ rows: Range<Int>, for owner: Owner) throws(ActionError) -> ImageRef {
        let size = format.dimensions(rows.count)
        return try ImageRef(width: size.width, height: size.height, scale: format.scale, wideGamut: format.isWideGamut, owner: owner) { context in
            context.interpolationQuality = .none
            try drawOutput(rows, lines: 0..<size.height, in: context)
        }
    }
    /// 可重复调用。
    func release() {
        blocks.forEach { $0.chunk?.drop() }
        folder.release()
    }
}
