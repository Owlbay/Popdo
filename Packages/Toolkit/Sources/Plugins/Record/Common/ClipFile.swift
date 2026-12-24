import AVFoundation
import Contracts

/// 编码并写盘的一方。只在 `ClipWriter` 的队列上用；测试据此模拟慢编码与盘满。
protocol ClipFile: AnyObject {
    /// 现在能不能再收一帧、一块声音。为假时不得追加。
    var takesVideo: Bool { get }
    var takesAudio: Bool { get }
    /// 时间必须严格递增。
    func video(_ buffer: CVPixelBuffer, at time: CMTime)
    func audio(_ block: CMSampleBuffer)
    /// 出错以后不再写，已经落盘的分片仍可读。
    var failure: (any Error)? { get }
    /// 封装成普通 MP4，最后一帧延续到 `end`。返回 false 即没有封装成，文件仍是分片的。
    func finish(at end: CMTime) async -> Bool
    /// 不要了，文件一并删掉。
    func cancel()
}

/// 分片 MP4：每 2 秒写出一段能独立解码的，意外退出最多丢最后一段。
final class MovieFile: ClipFile, @unchecked Sendable {   // 只在 `ClipWriter` 的队列上用；`finish` 里等的那一下别处不碰它
    private let writer: AVAssetWriter, videoInput: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor, audioInput: AVAssetWriterInput?

    /// 屏幕内容以文字为主，码率宁高勿糊。
    static func bitRate(_ width: Int, _ height: Int) -> Int { min(width * height * 4, 40_000_000) }

    init(url: URL, width: Int, height: Int, hasAudio: Bool) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.movieFragmentInterval = CMTime(value: 2, timescale: 1)
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            // 关键帧与分片对齐，不用前后参照的帧，每个分片才能独立解码。
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Self.bitRate(width, height), AVVideoMaxKeyFrameIntervalDurationKey: 2,
                                              AVVideoAllowFrameReorderingKey: false] as [String: Any],
        ])
        videoInput.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput)
        writer.add(videoInput)
        audioInput = hasAudio ? AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: AudioMixer.rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160_000,
        ]) : nil
        if let audioInput { audioInput.expectsMediaDataInRealTime = true; writer.add(audioInput) }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
    }
    private var isWriting: Bool { writer.status == .writing }
    var takesVideo: Bool { isWriting && videoInput.isReadyForMoreMediaData }
    var takesAudio: Bool { isWriting && audioInput?.isReadyForMoreMediaData == true }
    func video(_ buffer: CVPixelBuffer, at time: CMTime) { adaptor.append(buffer, withPresentationTime: time) }
    func audio(_ block: CMSampleBuffer) { audioInput?.append(block) }
    var failure: (any Error)? { writer.status == .failed ? writer.error ?? CocoaError(.fileWriteUnknown) : nil }
    func finish(at end: CMTime) async -> Bool {
        guard isWriting else { return false }
        videoInput.markAsFinished(); audioInput?.markAsFinished()
        writer.endSession(atSourceTime: end)
        await writer.finishWriting()
        return writer.status == .completed
    }
    func cancel() { writer.cancelWriting() }   // 文件由它删
}
