import Contracts
import Foundation
import Words

/// 用户在窗口里选的，存进偏好下次沿用。
struct GIFOptions: Codable, Equatable, Sendable {
    /// 长边至多多少。源比它小就用源的大小，不放大。
    var longEdge = 960
    var fps = 10
    var loops = true
    static let edges = [960, 640, 480], rates = [5, 10, 15]
    /// 不认识的一律换成默认的。
    var checked: Self {
        var checked = self
        if !Self.edges.contains(longEdge) { checked.longEdge = 960 }
        if !Self.rates.contains(fps) { checked.fps = 10 }
        return checked
    }
}

/// 从一段视频到一个动图，要做成什么样已经全部定下。
struct GIFExport: Sendable {
    /// 最长多少。
    static let longest = Duration.seconds(30)
    let video: VideoFile, start: Duration, width: Int, height: Int, loops: Bool
    /// 每帧停多久，百分之一秒，格式只能写到这么细。每秒 15 帧写成 7，实际约 14.3 帧；取帧也按它走，所以快慢不变。
    let delay: Int, count: Int

    init(_ video: VideoFile, _ range: Range<Duration>, _ options: GIFOptions) {
        self.video = video; start = range.lowerBound; loops = options.loops
        (width, height) = Self.size(of: video, longEdge: options.longEdge)
        delay = Int((100 / Double(options.fps)).rounded())
        count = max(1, Int((range.upperBound - range.lowerBound) / .milliseconds(delay * 10) + 1e-6))
    }
    static func size(of video: VideoFile, longEdge: Int) -> (width: Int, height: Int) {
        let scale = min(1, Double(longEdge) / Double(max(video.width, video.height)))
        return (max(1, Int((Double(video.width) * scale).rounded())), max(1, Int((Double(video.height) * scale).rounded())))
    }
    private var step: Duration { .milliseconds(delay * 10) }
    /// 编码时留着几帧。
    var workingBytes: Int { width * height * 4 * 2 }

    /// 从头到尾均匀抽，至多 `limit` 个。
    private static func spread(_ count: Int, limit: Int) -> [Int] { count <= limit ? Array(0..<count) : (0..<limit).map { $0 * (count - 1) / (limit - 1) } }

    // MARK: 导出

    /// 写到 `place`，边编边写。取消、出错时停在两帧之间，写了一半的由调用方删。
    /// - Parameter progress: 0 到 1，在后台线程上调用。
    @concurrent func write(to place: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        var census = GIFPalette.Census()
        let stills = video.stills(), canvas = Canvas(width: width, height: height)
        for index in Self.spread(count, limit: 16) {
            try Task.checkCancellation()
            canvas.draw(try await stills.image(at: start + step * index))
            census.add(canvas.pixels, count: width * height)
        }
        guard FileManager.default.createFile(atPath: place.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let file = try FileHandle(forWritingTo: place)
        defer { try? file.close() }
        let writer = try GIFWriter(width: width, height: height, palette: GIFPalette(census), delay: delay, loops: loops) { try file.write(contentsOf: $0) }
        var done = 0
        try await video.read(from: start, every: step, count: count, width: width, height: height) { canvas in
            try writer.add(canvas.pixels)
            done += 1
            progress(Double(done) / Double(count))
        }
        try writer.finish()
        try file.synchronize()   // 外置盘写满时到这里才报得出来
    }

    // MARK: 预估

    /// 真编 8 对均匀抽取的相邻帧，按帧数推算出大约多少字节。
    @concurrent func estimate() async throws -> Int64 {
        let stills = video.stills()
        func still(_ index: Int) async throws -> Canvas {
            try Task.checkCancellation()
            let canvas = Canvas(width: width, height: height)
            canvas.draw(try await stills.image(at: start + step * index))
            return canvas
        }
        var pairs: [(Canvas, Canvas)] = [], census = GIFPalette.Census()
        for index in Self.spread(max(1, count - 1), limit: 8) {
            let pair = (try await still(index), try await still(min(index + 1, count - 1)))
            census.add(pair.0.pixels, count: width * height); census.add(pair.1.pixels, count: width * height)
            pairs.append(pair)
        }
        let palette = GIFPalette(census)
        var first = 0, changes = 0
        for pair in pairs {
            try Task.checkCancellation()
            let writer = try GIFWriter(width: width, height: height, palette: palette, delay: delay, loops: loops) { _ in }
            try writer.add(pair.0.pixels)
            let whole = writer.bytes
            try writer.add(pair.1.pixels)
            if first == 0 { first = whole }
            changes += writer.bytes - whole
        }
        return Int64(first + changes * (count - 1) / pairs.count)
    }

    // MARK: 出错

    static func explain(_ error: any Error, else text: String = tr("导出出错")) -> ActionError {
        if let error = error as? ActionError { if case .failed(.diskFull, _) = error { return .failed(.diskFull, tr("磁盘已满")) }; return error }
        if error is CancellationError { return .cancelled }
        var next: NSError? = error as NSError
        while let error = next {
            if (error.domain, error.code) == (NSCocoaErrorDomain, CocoaError.fileWriteOutOfSpace.rawValue) || (error.domain, error.code) == (NSPOSIXErrorDomain, Int(ENOSPC)) { return .failed(.diskFull, tr("磁盘已满")) }
            next = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return .failed(.file, text)
    }
}
