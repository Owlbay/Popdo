import Contracts
import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import UniformTypeIdentifiers
import Words

/// 成图的宽度、缩放与色彩，一次长截图里不变。
struct PageFormat: Sendable {
    let width: Int, scale: CGFloat
    var isWideGamut = false
    var horizontal = false
    func dimensions(_ length: Int) -> (width: Int, height: Int) {
        horizontal ? (length, width) : (width, length)
    }
    static let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
    var space: CGColorSpace { CGColorSpace(name: isWideGamut ? CGColorSpace.displayP3 : CGColorSpace.sRGB)! }
    func bytes(_ rows: Int) -> Int { rows * width * 4 }
}

/// 成图里连续的若干行：先在内存里接，写满后存成 PNG。
final class Chunk: Sendable {
    /// `hold` 是处理位（`keep` 之后是普通占用），内存放掉时一起交还。`@unchecked`：画布只在锁里碰。
    private struct Buffer: @unchecked Sendable { let context: CGContext; var hold: Hold, used = 0 }
    private enum Content: Sendable { case memory(Buffer), file(URL), dropped }
    let name: String, capacity: Int
    private let content: Mutex<Content>

    init(name: String, rows: Int, format: PageFormat, hold: Hold) throws(ActionError) {
        guard let context = CGContext(data: nil, width: format.width, height: rows, bitsPerComponent: 8, bytesPerRow: 0, space: format.space, bitmapInfo: PageFormat.bitmap)
        else { hold.release(); throw .failed(.image, tr("内存不足")) }
        self.name = name; capacity = rows
        content = Mutex(.memory(Buffer(context: context, hold: hold)))
    }
    /// 已经接了几行。存盘后不再增加。
    var used: Int { content.withLock { if case .memory(let buffer) = $0 { buffer.used } else { capacity } } }

    func write(_ rows: Range<Int>, of frame: ScrollFrame) throws(ActionError) {
        try content.withLock { content throws(ActionError) in
            guard case .memory(var buffer) = content, let data = buffer.context.data, buffer.used + rows.count <= capacity else { throw .stale }
            let stride = buffer.context.bytesPerRow, length = buffer.context.width * 4, start = buffer.used
            try frame.readRows(rows) { row, bytes in (data + (start + row - rows.lowerBound) * stride).copyMemory(from: bytes, byteCount: length) }
            buffer.used += rows.count
            content = .memory(buffer)
        }
    }
    /// 取其中几行。存盘的当场解码，用完即弃。
    func image(_ rows: Range<Int>) throws(ActionError) -> CGImage {
        let whole: CGImage? = content.withLock {
            switch $0 {
            case .memory(let buffer): buffer.context.makeImage()
            case .file(let url): CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, [kCGImageSourceShouldCache: false] as CFDictionary) }
            case .dropped: nil
            }
        }
        guard let whole, let part = whole.cropping(to: CGRect(x: 0, y: rows.lowerBound, width: whole.width, height: rows.count)), part.height == rows.count
        else { throw .failed(.file, tr("长截图的临时文件读不出来")) }
        return part
    }
    fileprivate func stored(at url: URL) { settle(.file(url)) }
    /// 留在内存里但不再处理：换成 `hold` 记账，把处理位让给别人。已经不在内存里就什么也不做。
    fileprivate func keep(_ hold: Hold) {
        let old = content.withLock { content -> Hold in
            guard case .memory(var buffer) = content else { return hold }
            let old = buffer.hold
            buffer.hold = hold
            content = .memory(buffer)
            return old
        }
        old.release()
    }
    /// 放掉内存与处理位。文件随整个目录一起删。
    func drop() { settle(.dropped) }
    private func settle(_ next: Content) {
        // 处理位在锁外交还：等着它的人会立刻被放行。
        let hold = content.withLock { content -> Hold? in
            defer { content = next }
            if case .memory(let buffer) = content { return buffer.hold } else { return nil }
        }
        hold?.release()
    }
}

/// 分块暂存。同时在处理的最多两块：一块在接，一块在编码；再要一块就等编码完，已经接上的行不丢（LIT-03）。
/// 接好的行从不改写，所以记下 `pieces` 就能原样退回去。
actor ChunkStore {
    struct Piece: Sendable { let chunk: Chunk; var rows: Int }
    typealias Write = @Sendable (CGImage, URL) async throws -> Void

    private(set) var pieces: [Piece] = []
    /// 没存成的那一块仍在内存里，`retry()` 再存。这期间不要再接。
    private(set) var failure: ActionError?
    private var filling: Chunk?, sealing: Task<Void, Never>?, stuck: Chunk?
    private var count = 0, isClosed = false
    private let format: PageFormat, rows: Int, folder: URL, owner: Owner, workload: any Workload, job: any WorkJob, write: Write

    init(format: PageFormat, folder: URL, owner: Owner, workload: any Workload, job: any WorkJob, chunkRows: Int? = nil, write: @escaping Write = ChunkStore.png) {
        self.format = format; self.folder = folder; self.owner = owner; self.workload = workload; self.job = job; self.write = write
        rows = chunkRows ?? ScrollLimits.chunkRows(width: format.width)
    }
    static let png: Write = { image, url in
        // 这一句只露在 318 宽的提示条上，别处那句「无法编码 PNG」的英文在这里放不下，所以单独一个键。
        let failed = ActionError.failed(.image, tr(key: .init("scroll.chunk.png", defaultValue: "无法编码 PNG", comment: "长截图提示条上停住的原因，地方很窄，英文要短")))
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw failed }
        CGImageDestinationAddImage(out, image, nil)
        guard CGImageDestinationFinalize(out) else { throw failed }
        try (data as Data).write(to: url, options: .atomic)
    }

    /// 从末尾去掉 `trim` 行，再接上这几行。要么全部接上，要么抛错且什么都没变。
    func append(_ frame: ScrollFrame, _ rows: Range<Int>, trimming trim: Int = 0) async throws(ActionError) {
        if isClosed { throw .cancelled }
        let before = pieces
        do throws(ActionError) {
            cut(trim)
            var next = rows.lowerBound
            while next < rows.upperBound {
                let chunk = try await room(), part = next..<min(next + chunk.capacity - chunk.used, rows.upperBound)
                try chunk.write(part, of: frame)
                if let last = pieces.last, last.chunk === chunk { pieces[pieces.count - 1].rows += part.count } else { pieces.append(Piece(chunk: chunk, rows: part.count)) }
                next = part.upperBound
                if chunk.used == chunk.capacity, sealing == nil, failure == nil { filling = nil; seal(chunk) }
            }
        } catch { pieces = before; throw error }
    }
    private func cut(_ rows: Int) {
        var rows = rows
        while rows > 0, let last = pieces.popLast() {
            if last.rows > rows { pieces.append(Piece(chunk: last.chunk, rows: last.rows - rows)) }
            rows -= last.rows
        }
    }
    /// 退回到之前记下的样子。
    func restore(_ earlier: [Piece]) { pieces = earlier }

    /// 能接着写的那一块；没有就新开一块，必要时等上一块存好。
    private func room() async throws(ActionError) -> Chunk {
        if let filling {
            // 退回过就不能接着写：后面那几行别的记录可能还要用。
            let isTail = pieces.last.map { $0.chunk === filling && $0.rows == filling.used } ?? false
            if isTail, filling.used < filling.capacity { return filling }
            try await settle()
            self.filling = nil
            seal(filling)
        }
        let hold = try await job.take(.longImage, bytes: format.bytes(rows))
        if isClosed { hold.release(); throw .cancelled }
        count += 1
        let chunk = try Chunk(name: String(format: "chunk-%04d.png", count), rows: rows, format: format, hold: hold)
        filling = chunk
        return chunk
    }
    private func seal(_ chunk: Chunk) { sealing = Task { await store(chunk) } }
    private func store(_ chunk: Chunk) async {
        let url = folder.appending(path: chunk.name), write = write, used = chunk.used
        do throws(ActionError) {
            try await workload.ensureSpace(Int64(format.bytes(used)), at: folder)
            let image = try chunk.image(0..<used)
            try await owner.run(tr("长截图分块")) {
                do { try await write(image, url) } catch let error as CocoaError where error.code == .fileWriteOutOfSpace { throw ActionError.failed(.diskFull, tr("磁盘已满")) } catch let error as ActionError { throw error } catch { throw ActionError.failed(.file, tr("长截图的临时文件没有写成")) }
            } commit: { }
            chunk.stored(at: url)
        } catch { failure = error; stuck = chunk }
        sealing = nil
    }
    /// 等正在存的那一块。没存成就抛出原因。
    private func settle() async throws(ActionError) {
        await sealing?.value
        if isClosed { throw .cancelled }
        if let failure { throw failure }
    }
    /// 重存没存成的那一块，等到有结果。
    func retry() async {
        await sealing?.value
        guard let stuck, !isClosed else { return }
        self.stuck = nil; failure = nil
        seal(stuck)
        await sealing?.value
    }
    /// 不再接了，把最后一块也存盘。存不下也不算失败：那一两块留在内存里，照样能画、能保存到别处。
    /// 处理位一律交还：成图可能开着很久，不能让下一次长截图一直排队。
    func finish() async -> [Piece] {
        if let filling, (try? await settle()) != nil { self.filling = nil; seal(filling) }
        await sealing?.value
        if isClosed { return [] }
        for chunk in [filling, stuck].compactMap(\.self) {
            if pieces.contains(where: { $0.chunk === chunk }) { chunk.keep(owner.ledger.hold(label: tr("未存盘的长截图"), bytes: format.bytes(rows), for: owner)) } else { chunk.drop() }
        }
        filling = nil; stuck = nil
        return pieces
    }
    /// 放弃：内存、处理位都交还。正在编码的那一块停不下来，等它结束。
    func close() async {
        isClosed = true
        sealing?.cancel()
        await sealing?.value
        (pieces.map(\.chunk) + [filling, stuck].compactMap(\.self)).forEach { $0.drop() }
        pieces = []; filling = nil; stuck = nil
    }
}
