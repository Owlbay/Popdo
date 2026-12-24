import AVFoundation
import Contracts
import CoreGraphics
import Foundation
import ImageIO
@testable import RecordGIF
import ToolkitTestSupport

/// 合成的画面与视频。
enum Material {
    /// 一帧，每个像素由 `color(x, y)` 给 0xRRGGBB。
    static func pixels(_ width: Int, _ height: Int, _ color: (Int, Int) -> UInt32) -> [UInt32] {
        (0..<width * height).map { 0xFF00_0000 | color($0 % width, $0 / width) }
    }
    /// 把几帧编成动图。
    static func gif(_ width: Int, _ height: Int, _ frames: [[UInt32]], delay: Int = 10, loops: Bool = true) throws -> Data {
        var census = GIFPalette.Census(), data = Data()
        for frame in frames { frame.withUnsafeBufferPointer { census.add($0.baseAddress!, count: frame.count) } }
        let writer = try GIFWriter(width: width, height: height, palette: GIFPalette(census), delay: delay, loops: loops) { data.append($0) }
        for frame in frames { try frame.withUnsafeBufferPointer { try writer.add($0.baseAddress!) } }
        try writer.finish()
        return data
    }

    /// 一段视频，第 n 秒的亮度由 `luma` 给，每个时间点一帧。`hasCorner` 把左上角四分之一涂黑，看得出转没转；`bar` 是一根黑竖条的左边。
    static func video(_ size: (Int, Int) = (120, 80), at times: [Double], end: Double, turned: CGAffineTransform = .identity, hasCorner: Bool = false, bar: (@Sendable (Double) -> Int)? = nil, soundUntil: Double? = nil, to url: URL, luma: @Sendable (Double) -> UInt8 = { UInt8(40 + Int($0 * 20) % 180) }) async throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.0, AVVideoHeightKey: size.1])
        input.transform = turned
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1])
        if soundUntil != nil { writer.add(sound) }
        writer.startWriting(); writer.startSession(atSourceTime: .zero)
        for time in times {
            while !input.isReadyForMoreMediaData { if let error = writer.error { throw error }; try await Task.sleep(for: .milliseconds(1)) }
            adaptor.append(frame(size.0, size.1, luma: luma(time), hasCorner: hasCorner, bar: bar?(time)), withPresentationTime: CMTime(seconds: time, preferredTimescale: 600))
        }
        input.markAsFinished()
        if let soundUntil { sound.append(silence(soundUntil)); sound.markAsFinished() }
        writer.endSession(atSourceTime: CMTime(seconds: max(end, soundUntil ?? 0), preferredTimescale: 600))
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }
    /// 带透明通道的一段，160×96，每秒 10 帧。第 n 帧只有第 n 列有东西，上半截不透明，下半截半透明，其余全透明。
    static func clearVideo(frames: Int, to url: URL) async throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.proRes4444, AVVideoWidthKey: 160, AVVideoHeightKey: 96])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        writer.startWriting(); writer.startSession(atSourceTime: .zero)
        for index in 0..<frames {
            while !input.isReadyForMoreMediaData { if let error = writer.error { throw error }; try await Task.sleep(for: .milliseconds(1)) }
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 160, 96, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
            let buffer = made!
            CVPixelBufferLockBaseAddress(buffer, [])
            let base = CVPixelBufferGetBaseAddress(buffer)!, row = CVPixelBufferGetBytesPerRow(buffer)
            for y in 0..<96 { for x in 0..<160 { (base + y * row).assumingMemoryBound(to: UInt32.self)[x] = x / 16 != index % 10 ? 0 : y < 48 ? 0xFFFF_FFFF : 0x8080_8080 } }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 10))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: 10))
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }
    /// 只有目录的影片，画面仍在 `source` 里。
    static func reference(to source: URL, at url: URL) async throws {
        let whole = AVURLAsset(url: source), movie = AVMutableMovie()
        let track = try await whole.loadTracks(withMediaType: .video)[0], made = movie.addMutableTrack(withMediaType: .video, copySettingsFrom: track)!
        try made.insertTimeRange(try await track.load(.timeRange), of: track, at: .zero, copySampleData: false)
        try movie.writeHeader(to: url, fileType: .mov, options: .truncateDestinationToMovieHeaderOnly)
    }
    private static func silence(_ seconds: Double) -> CMSampleBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: true)!, count = Int(seconds * 48_000)
        let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        pcm.frameLength = pcm.frameCapacity
        memset(pcm.floatChannelData![0], 0, count * 4)
        var buffer: CMSampleBuffer?, timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription, sampleCount: count,
                             sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &buffer)
        CMSampleBufferSetDataBufferFromAudioBufferList(buffer!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: pcm.audioBufferList)
        return buffer!
    }
    static func frame(_ width: Int, _ height: Int, luma: UInt8, hasCorner: Bool = false, bar: Int? = nil) -> CVPixelBuffer {
        let buffer = FakeLiveSession.pixels(width: width, height: height)
        CVPixelBufferLockBaseAddress(buffer, [])
        let plane = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!, row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        memset(plane, Int32(luma), row * height)
        if hasCorner { for y in 0..<height / 2 { memset(plane + y * row, 16, width / 2) } }
        if let bar { for y in 0..<height { memset(plane + y * row + bar, 16, 40) } }
        memset(CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * (height / 2))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }
}

/// 用系统的解码器读回来，不信自己写的那一半。
struct Decoded {
    let width: Int, height: Int, count: Int
    /// 每帧多少秒。
    let delays: [Double]
    /// 0 即一直循环；nil 即没写，只放一次。
    let loops: Int?
    private let source: CGImageSource
    init?(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let first = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        self.source = source
        width = first.width; height = first.height; count = CGImageSourceGetCount(source)
        delays = (0..<count).map { index in
            let sheet = (CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            return sheet?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0
        }
        loops = Self.loops(in: data)
    }
    /// 系统把没写的也报成放一次，所以直接看文件里有没有那一段。
    private static func loops(in data: Data) -> Int? {
        guard let mark = data.range(of: Data("NETSCAPE2.0".utf8)) else { return nil }
        return Int(data[mark.upperBound + 2]) | Int(data[mark.upperBound + 3]) << 8
    }
    var seconds: Double { delays.reduce(0, +) }
    /// 某一帧的样子，每像素 0xRRGGBB。
    func pixels(_ index: Int) -> [UInt32] {
        let image = CGImageSourceCreateImageAtIndex(source, index, nil)!
        var out = [UInt32](repeating: 0, count: width * height)
        let context = CGContext(data: &out, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return out.map { $0 & 0xFF_FFFF }
    }
    /// 某一帧某处的绿色分量，灰图上就是灰度。
    func gray(_ index: Int, x: Double = 0.75, y: Double = 0.75) -> Int { Int(pixels(index)[Int(Double(height) * y) * width + Int(Double(width) * x)] >> 8 & 0xFF) }
}
