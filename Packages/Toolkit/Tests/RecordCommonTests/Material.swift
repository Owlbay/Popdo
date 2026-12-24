import AVFoundation
import Contracts
import LiveCapture
@testable import RecordCommon
import ToolkitTestSupport
import WorkBudget

/// 合成的画面与声音。
enum Material {
    static func frame(_ width: Int = 160, _ height: Int = 90, luma: UInt8 = 60) -> CVPixelBuffer {
        let buffer = FakeLiveSession.pixels(width: width, height: height)
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!, Int32(luma), CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) * height)
        memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * (height / 2))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }
    /// 一段声音，值由 `value(秒)` 给，各声道一样；`isPlanar` 是系统声音的样子，单声道是麦克风的样子。
    static func sound(from start: Double, seconds: Double, rate: Double = 48_000, channels: AVAudioChannelCount = 2, isPlanar: Bool = true, value: (Double) -> Float) -> CMSampleBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: !isPlanar)!, count = Int((seconds * rate).rounded())
        let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        pcm.frameLength = pcm.frameCapacity
        for channel in 0..<Int(channels) {
            let out = pcm.floatChannelData![isPlanar ? channel : 0], step = isPlanar ? 1 : Int(channels), first = isPlanar ? 0 : channel
            for index in 0..<count { out[first + index * step] = value(start + Double(index) / rate) }
        }
        var buffer: CMSampleBuffer?, timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(rate)), presentationTimeStamp: CMTime(seconds: start, preferredTimescale: 48_000), decodeTimeStamp: .invalid)
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription, sampleCount: count,
                             sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &buffer)
        CMSampleBufferSetDataBufferFromAudioBufferList(buffer!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: pcm.audioBufferList)
        return buffer!
    }
    static func sine(_ frequency: Double, _ level: Float = 0.3) -> (Double) -> Float { { level * Float(sin(2 * .pi * frequency * $0)) } }
    static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 48_000) }
    static let geometry = LiveGeometry(width: 160, height: 90, scale: 2, fps: 30)

    /// 读回文件里的声音，48 kHz 左声道。
    static func audio(of url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url), track = try await asset.loadTracks(withMediaType: .audio)[0], reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32,
                                                                              AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
        reader.add(output)
        guard reader.startReading() else { throw reader.error! }
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let data = buffer.dataBuffer else { continue }
            var chunk = [Float](repeating: 0, count: CMBlockBufferGetDataLength(data) / 4)
            CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: chunk.count * 4, destination: &chunk)
            samples += stride(from: 0, to: chunk.count, by: 2).map { chunk[$0] }
        }
        return samples
    }
    /// 读回每一帧的时间与正中的亮度。
    static func frames(of url: URL) async throws -> [(time: Double, luma: Int)] {
        let asset = AVURLAsset(url: url), track = try await asset.loadTracks(withMediaType: .video)[0], reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        reader.add(output)
        guard reader.startReading() else { throw reader.error! }
        var frames: [(Double, Int)] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = sample.imageBuffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            let plane = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!, row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            frames.append((sample.presentationTimeStamp.seconds, Int(plane.load(fromByteOffset: CVPixelBufferGetHeight(buffer) / 2 * row + CVPixelBufferGetWidth(buffer) / 2, as: UInt8.self))))
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        }
        return frames
    }
    /// 只有目录的影片，画面仍在 `source` 里。
    static func reference(to source: URL, at url: URL) async throws {
        let whole = AVURLAsset(url: source), movie = AVMutableMovie()
        let track = try await whole.loadTracks(withMediaType: .video)[0], made = movie.addMutableTrack(withMediaType: .video, copySettingsFrom: track)!
        try made.insertTimeRange(try await track.load(.timeRange), of: track, at: .zero, copySampleData: false)
        try movie.writeHeader(to: url, fileType: .mov, options: .truncateDestinationToMovieHeaderOnly)
    }
    /// 某个频率有多强，0 到 1。
    static func strength(of frequency: Double, in samples: ArraySlice<Float>) -> Float {
        var real = 0.0, imaginary = 0.0
        for (index, sample) in samples.enumerated() { let angle = 2 * .pi * frequency * Double(index) / 48_000; real += Double(sample) * cos(angle); imaginary += Double(sample) * sin(angle) }
        return Float(2 * (real * real + imaginary * imaginary).squareRoot() / Double(max(1, samples.count)))
    }
}

/// 可以变慢、写满的文件。不编码，只记下来的东西。
final class ScriptedFile: ClipFile, @unchecked Sendable {   // 只在 `ClipWriter` 的队列上用，测试在它停下之后才读
    var isSlow = false, isSlowAudio = false
    var failure: (any Error)?
    /// 写到第几帧出错。
    var breaksAt: (frame: Int, error: any Error)?
    private(set) var times: [Double] = [], blocks = 0, end: Double?, isCancelled = false
    var takesVideo: Bool { !isSlow && failure == nil }
    var takesAudio: Bool { !isSlowAudio && failure == nil }
    func video(_ buffer: CVPixelBuffer, at time: CMTime) { times.append(time.seconds); if let breaksAt, times.count == breaksAt.frame { failure = breaksAt.error } }
    func audio(_ block: CMSampleBuffer) { blocks += 1 }
    func finish(at end: CMTime) async -> Bool { self.end = end.seconds; return failure == nil }
    func cancel() { isCancelled = true }
}

/// 真的写盘，封装却一直不回来。
final class StuckFile: ClipFile, @unchecked Sendable {
    private let movie: MovieFile, gate: Gate
    init(_ url: URL, _ gate: Gate) throws { movie = try MovieFile(url: url, width: Material.geometry.width, height: Material.geometry.height, hasAudio: true); self.gate = gate }
    var takesVideo: Bool { movie.takesVideo }
    var takesAudio: Bool { movie.takesAudio }
    var failure: (any Error)? { movie.failure }
    func video(_ buffer: CVPixelBuffer, at time: CMTime) { movie.video(buffer, at: time) }
    func audio(_ block: CMSampleBuffer) { movie.audio(block) }
    func finish(at end: CMTime) async -> Bool { await gate.wait(); return await movie.finish(at: end) }
    func cancel() { movie.cancel() }
}

/// 一个写入器连同它的外界。
@MainActor final class WriterRig {
    let folder = FileManager.default.temporaryDirectory.appending(path: "ClipTests-\(UUID().uuidString)")
    let ledger = Ledger(), pressure = FakePressure()
    private(set) var events: [ClipWriter.Event] = []
    var sources: Set<LiveSource>
    /// 写到别处，如片段库里。
    var place: URL?
    var url: URL { place ?? folder.appending(path: "clip.mp4") }
    private(set) var writer: ClipWriter!, job: (any WorkJob)!
    init(_ sources: Set<LiveSource> = []) throws {
        self.sources = sources
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func begin() throws -> any WorkJob {
        let job = try WorkCenter(pressure: pressure).service(for: ledger.host).begin("录屏", .recording)
        self.job = job
        return job
    }
    @discardableResult func open(_ geometry: LiveGeometry = Material.geometry, room: @escaping @Sendable () async -> Int64? = { nil }) async throws -> ClipWriter {
        writer = try await ClipWriter(url: url, geometry: geometry, sources: { [unowned self] in sources }, job: begin(), room: room) { [weak self] in self?.events.append($0) }
        return writer
    }
    @discardableResult func open(_ file: any ClipFile & Sendable, patience: ClipWriter.Patience = .init(), room: @escaping @Sendable () async -> Int64? = { nil }) async throws -> ClipWriter {
        writer = try await ClipWriter(url: url, fps: 30, patience: patience, sources: { [unowned self] in sources }, job: begin(), room: room, onEvent: { [weak self] in self?.events.append($0) }) { _ in file }
        return writer
    }
    /// 送一帧，时间是会话时间。
    func frame(_ seconds: Double, _ buffer: CVPixelBuffer? = nil, status: LiveFrame.Status = .complete) {
        writer.video(LiveFrame(buffer: status == .idle ? nil : buffer ?? Material.frame(), time: Material.time(seconds), status: status))
    }
    func sound(_ source: LiveSource, at seconds: Double, _ buffer: CMSampleBuffer) { writer.audio(LiveSamples(buffer: buffer, time: Material.time(seconds), source: source)) }
    /// 照内容的速度喂，每 0.1 秒停一下等编码跟上。`sound` 给出那一路的波形。
    func feed(_ range: Range<Double>, fps: Int = 30, system: ((Double) -> Float)? = nil, microphone: ((Double) -> Float)? = nil, luma: (Double) -> UInt8 = { UInt8(40 + Int($0 * 30) % 150) }) async {
        let steps = Int(((range.upperBound - range.lowerBound) * 10).rounded())
        for step in 0..<steps {
            let start = range.lowerBound + Double(step) / 10
            for index in 0..<fps / 10 { let time = start + Double(index) / Double(fps); frame(time, Material.frame(luma: luma(time))); if fps > 20 { await writer.settled() } }
            if let system { sound(.system, at: start, Material.sound(from: start, seconds: 0.1, value: system)) }
            if let microphone { sound(.microphone, at: start, Material.sound(from: start, seconds: 0.1, channels: 1, value: microphone)) }
            await writer.settled()
        }
    }
    func waiting() -> [Ledger.Entry] { ledger.entries().filter { $0.label != "录屏" && $0.bytes > 0 } }
}
