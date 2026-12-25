import AVFoundation
import Contracts
import CoreGraphics
import RecordCommon
import Synchronization
import VideoToolbox

/// 一段本地视频，只读，忽略声音。取帧与播放都经 `file` 打开。
struct VideoFile: Sendable, Equatable {
    let file: LocalVideo, duration: Duration
    /// 转正以后的大小。
    let width: Int, height: Int
    /// 第一帧的时间。有的视频开头一小段没有画面，按第一帧算。
    private let first: Duration
    /// 原始大小，与从它转正、挪回原点的变换。
    private let natural: CGSize, transform: CGAffineTransform

    /// 打不开、没有画面或解不了码都是 nil。
    @concurrent static func open(_ url: URL) async -> VideoFile? {
        guard let file = LocalVideo(url), let (duration, isProtected) = try? await file.asset.load(.duration, .hasProtectedContent), !isProtected, duration.isNumeric,
              let track = try? await file.asset.loadTracks(withMediaType: .video).first,
              let (size, transform, segments, isDecodable) = try? await track.load(.naturalSize, .preferredTransform, .segments, .isDecodable), isDecodable,
              let head = segments.first(where: { !$0.isEmpty })?.timeMapping.target, let tail = segments.last(where: { !$0.isEmpty })?.timeMapping.target else { return nil }
        // 声音常比画面长出一点，那一截没有东西可取。
        let end = min(duration, tail.end), upright = CGRect(origin: .zero, size: size).applying(transform)
        guard end.isNumeric, end > head.start, upright.width >= 1, upright.height >= 1 else { return nil }
        let video = VideoFile(file: file, duration: Duration(end), width: Int(upright.width.rounded()), height: Int(upright.height.rounded()), first: Duration(head.start),
                              natural: size, transform: transform.concatenating(CGAffineTransform(translationX: -upright.minX, y: -upright.minY)))
        // 文件头完好、内容坏了的，到这里才看得出来。
        guard (try? await video.stills(longEdge: 64).image(at: .zero)) != nil else { return nil }
        return video
    }

    // MARK: 几张

    /// 按时间取几张，已经转正。
    struct Stills {
        fileprivate let generator: AVAssetImageGenerator, first: Duration
        /// 不晚于 `time` 的最近一帧。
        func image(at time: Duration) async throws -> CGImage { try await generator.image(at: max(time, first).media).image }
    }
    /// - Parameter longEdge: 长边至多多少；nil 即原大小。
    func stills(longEdge: Int? = nil) -> Stills {
        let generator = AVAssetImageGenerator(asset: file.asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
        if let longEdge { generator.maximumSize = CGSize(width: longEdge, height: longEdge) }
        return Stills(generator: generator, first: first)
    }

    // MARK: 一段

    /// 从头到尾读一段，每个时间点交出不晚于它的最近一帧，画在同一张画布上。Task 取消时停在两帧之间。
    func read(from start: Duration, every step: Duration, count: Int, width: Int, height: Int, _ body: (Canvas) throws -> Void) async throws {
        let canvas = Canvas(width: width, height: height), upright = CGSize(width: self.width, height: self.height)
        var frames: Frames?, stalls = 0
        for index in 0..<count {
            let time = start + step * index
            while true {
                try Task.checkCancellation()
                do {
                    if frames == nil {
                        // 机器忙时读取器偶尔漏掉开头那一帧，还照样报完成，所以头一帧单独取；它后面的不会漏。
                        canvas.draw(try await stills().image(at: time))
                        frames = try await Frames(file, from: time, to: start + step * count)
                    }
                    if let image = try await frames?.latest(at: time) { canvas.draw(image, natural: natural, transform: transform, upright: upright) }
                    break
                } catch is Frames.Stalled where stalls < 2 { stalls += 1; frames = nil }   // 从这里换一个接着读
            }
            try autoreleasepool { try body(canvas) }
        }
    }
}

/// 按时间往后解码，在自己的队列上等。系统的读取器在机器很忙时极偶尔会一去不回，`cancelReading` 也叫不醒；
/// 那就连同它的线程一起丢下，不能连累取消与停用。
final class Frames: @unchecked Sendable {   // `next` 只在队列上碰
    struct Stalled: Error {}
    /// 多久没有答复算一去不回。
    @TaskLocal static var patience = 20.0
    /// 测试用：每次解码之前调用，假装卡住。
    @TaskLocal static var beforeDecoding: @Sendable () -> Void = {}

    private let reader: AVAssetReader, output: AVAssetReaderTrackOutput, queue = DispatchQueue(label: "动图取帧", autoreleaseFrequency: .workItem)   // 不译：内部
    private let patience = Frames.patience, beforeDecoding = Frames.beforeDecoding
    private var next: CMSampleBuffer?, hasBegun = false

    init(_ file: LocalVideo, from start: Duration, to end: Duration) async throws {
        let asset = file.asset
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
        reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: start.media, end: end.media)
        output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw CocoaError(.fileReadCorruptFile) }
        reader.add(output)
    }
    deinit { reader.cancelReading() }

    /// 不晚于 `time` 的最近一帧，还没转正。没有比上次更新的就是 nil。时间只能往后走。
    func latest(at time: Duration) async throws -> CGImage? {
        let answer = Answer()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                answer.wait(continuation)
                queue.async { [self] in answer.send(Result { try decode(until: time.media) }) }
                DispatchQueue.global().asyncAfter(deadline: .now() + patience) { answer.send(.failure(Stalled())) }
            }
        } onCancel: { answer.send(.failure(CancellationError())) }
    }
    private func decode(until time: CMTime) throws -> CGImage? {
        if !hasBegun {
            hasBegun = true
            guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
            next = try copy()
        }
        var current: CMSampleBuffer?
        while let sample = next, sample.presentationTimeStamp <= time { current = sample; next = try copy() }
        guard let buffer = current?.imageBuffer else { return nil }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image)
        guard let image else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }
    private func copy() throws -> CMSampleBuffer? {
        beforeDecoding()
        while let sample = output.copyNextSampleBuffer() { if sample.imageBuffer != nil { return sample } }
        if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        return nil
    }
    /// 谁先到算谁的。
    private final class Answer: Sendable {
        private struct State { var result: Result<CGImage?, any Error>?, waiter: CheckedContinuation<CGImage?, any Error>?, isDone = false }
        private let state = Mutex(State())
        func wait(_ waiter: CheckedContinuation<CGImage?, any Error>) {
            let early = state.withLock { if $0.result == nil { $0.waiter = waiter }; return $0.result }
            early.map { waiter.resume(with: $0) }
        }
        func send(_ result: Result<CGImage?, any Error>) {
            state.withLock { state -> CheckedContinuation<CGImage?, any Error>? in
                guard !state.isDone else { return nil }
                state.isDone = true
                if state.waiter == nil { state.result = result }
                defer { state.waiter = nil }
                return state.waiter
            }?.resume(with: result)
        }
    }
}
extension Duration {
    fileprivate init(_ time: CMTime) { self = .nanoseconds(time.convertScale(1_000_000_000, method: .default).value) }
    var media: CMTime {
        let (seconds, attoseconds) = components
        return CMTime(value: seconds * 1_000_000_000 + attoseconds / 1_000_000_000, timescale: 1_000_000_000)
    }
}

/// 缩到成品大小的一帧，sRGB，不透明：视频里透明的地方是黑的。
final class Canvas {
    let width: Int, height: Int
    private let context: CGContext
    init(width: Int, height: Int) {
        self.width = width; self.height = height
        context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.interpolationQuality = .high   // 字缩小以后还认得出
    }
    var pixels: Pixels { UnsafePointer(context.data!.assumingMemoryBound(to: UInt32.self)) }
    /// 已经转正的。
    func draw(_ image: CGImage) { clear(); context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height)) }
    /// 同一张画布反复用；不先铺满，透明处会一直留着前面的画面。
    private func clear() {
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }
    /// 视频里的变换以左上角为原点，画布以左下角为原点。
    fileprivate func draw(_ image: CGImage, natural: CGSize, transform: CGAffineTransform, upright: CGSize) {
        clear()
        context.saveGState()
        context.translateBy(x: 0, y: CGFloat(height)); context.scaleBy(x: 1, y: -1)
        context.scaleBy(x: CGFloat(width) / upright.width, y: CGFloat(height) / upright.height)
        context.concatenate(transform)
        context.translateBy(x: 0, y: natural.height); context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: natural))
        context.restoreGState()
    }
}
