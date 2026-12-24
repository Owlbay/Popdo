import Foundation
import SpeechCommon
import Synchronization

/// 样本从采集队列进来的地方：系统识别时直接转给识别器、不留；外接时攒成片段。顺便算音量。
final class SampleTap: Sendable {
    private struct State { var clip: [Int16] = [], energy = 0.0, count = 0, hasStarted = false }
    private let state = Mutex(State()), keeps: Bool
    private let speech: (any SpeechTask)?, level: @Sendable (Double) -> Void
    /// 每 0.1 秒的样本报一次音量，不用计时器。
    private static let stride = AudioClip.sampleRate / 10

    /// - Parameter level: 第一块样本到了立即叫一次，之后约每秒 10 次。
    init(speech: (any SpeechTask)?, level: @escaping @Sendable (Double) -> Void) {
        self.speech = speech; keeps = speech == nil; self.level = level
    }
    func take(_ samples: [Int16]) {
        if samples.isEmpty { return }
        speech?.append(samples)
        let energy = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
        let loudness: Double? = state.withLock { state in
            if keeps { state.clip.append(contentsOf: samples.prefix(AudioClip.maximumSamples - state.clip.count)) }
            state.energy += energy; state.count += samples.count
            guard state.count >= Self.stride || !state.hasStarted else { return nil }
            defer { state.energy = 0; state.count = 0; state.hasStarted = true }
            return (state.energy / Double(state.count)).squareRoot() / 32768
        }
        if let loudness { level(Self.height(loudness)) }
    }
    /// 取走片段，自己不再留。
    func drain() -> AudioClip { AudioClip(samples: state.withLock { state in defer { state.clip = [] }; return state.clip }) }

    /// 按分贝换成 0…1：−50 dB 以下算安静，−10 dB 到顶。
    static func height(_ loudness: Double) -> Double { loudness <= 0 ? 0 : min(1, max(0, (20 * log10(loudness) + 50) / 40)) }
}
