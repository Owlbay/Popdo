import Accelerate
import AVFoundation
import LiveCapture

/// 把一路或两路声音落到同一条时间轴上，连续地交出 48 kHz 双声道的块：缺口补静音，重叠丢掉。只在 `ClipWriter` 的队列上用。
///
/// 只有一路时样本值原样通过。补齐缺口不能省：声音轨跟不上画面时，写入器的分片写不出去，成片也会短掉（已实测）。
final class AudioMixer {
    static let rate: Double = 48_000
    /// 每块多少帧，与 AAC 的包一样长。
    static let block = 1024
    /// 与时间戳差过 10 毫秒才对齐，平时首尾相接。
    private static let tolerance = 480
    /// 一路没有送来时最多等多久。
    private static let patience = Int(rate)

    private final class Track {
        /// 交错的左右声道；`start` 是第一帧在时间轴上的位置。
        var samples: [Float] = [], start = 0
        var end: Int { start + samples.count / 2 }
        var converter: AVAudioConverter?
        /// 转换器成批交出，收下的声音总有一点还没出来。对时间戳时算上它，否则会当成缺口。
        var held = 0.0
        /// 重叠的部分还要丢掉多少帧。
        var skip = 0
        func add(_ frames: [Float]) {
            let dropped = min(skip, frames.count / 2)
            skip -= dropped
            samples.append(contentsOf: frames[(dropped * 2)...])
        }
        /// 交出还没出来的。
        func flush() {
            if let converter { add(AudioMixer.run(converter, nil, room: 4096) ?? []); converter.reset() }
            held = 0
        }
    }
    private let tracks: [LiveSource: Track]
    /// 下一块从哪里开始。
    private var position = 0
    /// 混音前麦克风的峰值，读走即清。
    private var peak: Float = 0

    init(_ sources: Set<LiveSource>) { tracks = Dictionary(uniqueKeysWithValues: sources.map { ($0, Track()) }) }
    func takePeak() -> Float { defer { peak = 0 }; return peak }

    func append(_ buffer: CMSampleBuffer, at time: CMTime, from source: LiveSource) {
        guard let track = tracks[source], let pcm = Self.pcm(buffer) else { return }
        if track.samples.isEmpty { track.start = max(track.start, position) }
        let place = Int((time.seconds * Self.rate).rounded())
        if abs(place - track.end - Int(track.held)) > Self.tolerance {
            track.flush()
            let gap = place - track.end
            if gap > 0 { track.samples.append(contentsOf: repeatElement(0, count: gap * 2)) }
            track.skip = max(0, -gap)
        }
        guard let chunk = Self.stereo(pcm, track) else { return }
        if source == .microphone { peak = max(peak, vDSP.maximumMagnitude(chunk)) }
        track.add(chunk)
    }
    /// 凑得齐的整块。画面已经走到 `time` 而某一路还没来，等满一秒就按静音算。
    func take(upTo time: CMTime) -> [CMSampleBuffer] {
        let now = max(Int(time.seconds * Self.rate), tracks.values.map(\.end).max() ?? 0)
        return cut(to: max(tracks.values.map { max($0.end, position) }.min() ?? 0, now - Self.patience), isLast: false)
    }
    /// 剩下的全部，补到 `end` 为止。
    func finish(at end: CMTime) -> [CMSampleBuffer] {
        tracks.values.forEach { $0.flush() }
        return cut(to: Int((end.seconds * Self.rate).rounded()), isLast: true)
    }

    private func cut(to limit: Int, isLast: Bool) -> [CMSampleBuffer] {
        var blocks: [CMSampleBuffer] = []
        let first = position
        while position < limit, isLast || position + Self.block <= limit {
            let count = min(Self.block, limit - position)
            var mixed = [Float](repeating: 0, count: count * 2)
            for track in tracks.values {
                let from = max(position, track.start), to = min(position + count, track.end)
                guard from < to else { continue }
                track.samples.withUnsafeBufferPointer { samples in
                    mixed.withUnsafeMutableBufferPointer { out in
                        vDSP_vadd(out.baseAddress! + (from - position) * 2, 1, samples.baseAddress! + (from - track.start) * 2, 1, out.baseAddress! + (from - position) * 2, 1, vDSP_Length((to - from) * 2))
                    }
                }
            }
            if tracks.count > 1 { mixed = vDSP.clip(mixed, to: -1...1) }
            if let block = Self.buffer(mixed, at: position) { blocks.append(block) }
            position += count
        }
        if position > first {
            for track in tracks.values where track.start < position {
                track.samples.removeFirst(min((position - track.start) * 2, track.samples.count))
                track.start = position
            }
        }
        return blocks
    }

    // MARK: 格式

    private static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: true)!
    private static func pcm(_ buffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = buffer.formatDescription, buffer.numSamples > 0,
              let pcm = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(cmAudioFormatDescription: description), frameCapacity: AVAudioFrameCount(buffer.numSamples)) else { return nil }
        pcm.frameLength = pcm.frameCapacity
        return CMSampleBufferCopyPCMDataIntoAudioBufferList(buffer, at: 0, frameCount: Int32(buffer.numSamples), into: pcm.mutableAudioBufferList) == noErr ? pcm : nil
    }
    /// 单声道两边一样响；多于两路的只取前两路。
    private static func stereo(_ pcm: AVAudioPCMBuffer, _ track: Track) -> [Float]? {
        let input = pcm.format, channels = Int(input.channelCount), frames = Int(pcm.frameLength)
        if input.sampleRate == rate, let data = pcm.floatChannelData {
            // 采样率相同就不经转换器，样本值原样、当场交出。
            let step = input.isInterleaved ? channels : 1, right = channels > 1 ? (input.isInterleaved ? data[0] + 1 : data[1]) : data[0]
            var out = [Float](repeating: 0, count: frames * 2), planes = DSPSplitComplex(realp: data[0], imagp: right)
            out.withUnsafeMutableBytes { vDSP_ztoc(&planes, vDSP_Stride(step), $0.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(frames)) }
            return out
        }
        // 换了设备格式就换一个转换器；重采样有内部状态，同一格式要一直用同一个。
        if track.converter?.inputFormat != input {
            track.flush()
            track.converter = AVAudioConverter(from: input, to: format)
            track.converter?.channelMap = [0, channels > 1 ? 1 : 0]
            track.converter?.primeMethod = .none   // 不要开头那一小段空白，时间戳由这里自己对
        }
        let expected = Double(frames) * rate / input.sampleRate
        guard let converter = track.converter, let out = run(converter, pcm, room: AVAudioFrameCount(expected + track.held) + 4096) else { return nil }
        track.held += expected - Double(out.count / 2)
        return out
    }
    /// - Parameter pcm: nil 即把里面剩下的都交出来。
    private static func run(_ converter: AVAudioConverter, _ pcm: AVAudioPCMBuffer?, room: AVAudioFrameCount) -> [Float]? {
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return nil }
        nonisolated(unsafe) var pending = pcm   // 闭包在 `convert` 里当场用完
        let isLast = pcm == nil
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            defer { pending = nil }
            status.pointee = isLast ? .endOfStream : pending == nil ? .noDataNow : .haveData
            return pending
        }
        return error == nil ? Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength) * 2)) : nil
    }
    private static func buffer(_ samples: [Float], at position: Int) -> CMSampleBuffer? {
        let bytes = samples.count * MemoryLayout<Float>.size
        var data: CMBlockBuffer?, buffer: CMSampleBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &data) == noErr, let data,
              CMBlockBufferReplaceDataBytes(with: samples, blockBuffer: data, offsetIntoDestination: 0, dataLength: bytes) == noErr,
              CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: data, formatDescription: format.formatDescription, sampleCount: samples.count / 2,
                                                                   presentationTimeStamp: CMTime(value: CMTimeValue(position), timescale: CMTimeScale(rate)),
                                                                   packetDescriptions: nil, sampleBufferOut: &buffer) == noErr else { return nil }
        return buffer
    }
}
