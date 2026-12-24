import AVFoundation
import LiveCapture
@testable import RecordCommon
import Testing

/// 纯计算。
@Suite struct 混音 {
    /// 全部块接起来的左声道，并核对块与块首尾相接。
    private func join(_ blocks: [CMSampleBuffer]) -> [Float] {
        var out: [Float] = []
        for block in blocks {
            #expect(abs(block.presentationTimeStamp.seconds * 48_000 - Double(out.count)) < 0.5)
            var chunk = [Float](repeating: 0, count: block.numSamples * 2)
            CMBlockBufferCopyDataBytes(block.dataBuffer!, atOffset: 0, dataLength: chunk.count * 4, destination: &chunk)
            out += stride(from: 0, to: chunk.count, by: 2).map { chunk[$0] }
        }
        return out
    }

    @Test func 只有一路时原样通过() {
        let mixer = AudioMixer([.system]), wave = Material.sine(440, 1.4)   // 超过 1 的也不动
        var blocks: [CMSampleBuffer] = []
        for step in 0..<10 {
            let start = Double(step) / 10
            mixer.append(Material.sound(from: start, seconds: 0.1, isPlanar: step % 2 == 0, value: wave), at: Material.time(start), from: .system)
            blocks += mixer.take(upTo: Material.time(start))
        }
        #expect(blocks.count == 46 && blocks.allSatisfy { $0.numSamples == 1024 })   // 凑满一块才交
        let out = join(blocks + mixer.finish(at: Material.time(1)))
        #expect(out.count == 48_000 && out.enumerated().allSatisfy { abs($1 - wave(Double($0) / 48_000)) < 1e-5 })
    }
    @Test func 两路相加并限幅() {
        let mixer = AudioMixer([.system, .microphone])
        mixer.append(Material.sound(from: 0, seconds: 1) { $0 < 0.5 ? 0.25 : 0.8 }, at: .zero, from: .system)
        #expect(mixer.take(upTo: .zero).isEmpty)   // 麦克风还没来，等它
        mixer.append(Material.sound(from: 0, seconds: 1, channels: 1) { _ in 0.5 }, at: .zero, from: .microphone)
        let out = join(mixer.finish(at: Material.time(1)))
        #expect(out[100] == 0.75 && out[47_000] == 1)
        #expect(mixer.takePeak() == 0.5 && mixer.takePeak() == 0)
    }
    @Test func 采样率与声道不同的麦克风_落在同一条时间轴上() {
        let mixer = AudioMixer([.system, .microphone])
        for step in 0..<20 {
            let start = Double(step) / 10
            mixer.append(Material.sound(from: start, seconds: 0.1) { _ in 0 }, at: Material.time(start), from: .system)
            mixer.append(Material.sound(from: start, seconds: 0.1, rate: 44_100, channels: 1, value: Material.sine(1000)), at: Material.time(start), from: .microphone)
        }
        let out = join(mixer.finish(at: Material.time(2)))
        #expect(out.count == 96_000)
        let strength = Material.strength(of: 1000, in: out[4800..<91_200])
        #expect(strength > 0.29, "\(strength)")
        // 除了这一个音，别的什么都没有：转换器里还没出来的被当成缺口时，每次对齐都会留下毛刺。
        let steady = out[4800..<91_200], rest = steady.reduce(0) { $0 + $1 * $1 } / Float(steady.count) - strength * strength / 2
        #expect(rest < 1e-6, "\(rest)")
    }
    @Test func 缺口补静音_重叠丢掉_差一点点不动() {
        let mixer = AudioMixer([.system]), one: (Double) -> Float = { _ in 0.5 }
        mixer.append(Material.sound(from: 0, seconds: 0.5, value: one), at: .zero, from: .system)
        mixer.append(Material.sound(from: 0.4, seconds: 0.2, value: one), at: Material.time(0.4), from: .system)   // 前 0.1 秒重叠
        mixer.append(Material.sound(from: 0.605, seconds: 0.1, value: one), at: Material.time(0.605), from: .system)   // 差 5 毫秒，接着放
        mixer.append(Material.sound(from: 1, seconds: 0.5, value: one), at: Material.time(1), from: .system)
        let out = join(mixer.finish(at: Material.time(2)))
        #expect(out.count == 96_000)
        #expect(out[..<33_600].allSatisfy { $0 == 0.5 } && out[33_600..<48_000].allSatisfy { $0 == 0 })
        #expect(out[48_000..<72_000].allSatisfy { $0 == 0.5 } && out[72_000...].allSatisfy { $0 == 0 })
    }
    @Test func 一路迟迟不来_满一秒按静音算_迟到的不倒插() {
        let mixer = AudioMixer([.system, .microphone])
        mixer.append(Material.sound(from: 0, seconds: 2) { _ in 0.25 }, at: .zero, from: .system)
        var blocks = mixer.take(upTo: Material.time(2))
        #expect(blocks.count == 46)   // 只交到 1 秒处
        mixer.append(Material.sound(from: 0, seconds: 2, channels: 1) { _ in 0.5 }, at: .zero, from: .microphone)
        blocks += mixer.finish(at: Material.time(2))
        let out = join(blocks)
        #expect(out.count == 96_000 && out[..<47_104].allSatisfy { $0 == 0.25 } && out[47_104...].allSatisfy { $0 == 0.75 })
    }
    @Test func 麦克风时钟走得快_误差始终不超过十毫秒() {
        let mixer = AudioMixer([.microphone])
        var blocks: [CMSampleBuffer] = []
        // 每块名义 100 毫秒，实际多出 0.5%。每秒过半时响一声；对齐时丢的是块的开头，碰不到它。
        for step in 0..<600 {
            let start = Double(step) / 10
            mixer.append(Material.sound(from: 0, seconds: 4824.0 / 48_000, channels: 1) { step % 10 == 5 && $0 >= 0.05 && $0 < 0.06 ? 0.5 : 0 }, at: Material.time(start), from: .microphone)
            blocks += mixer.take(upTo: Material.time(start))
        }
        let out = join(blocks + mixer.finish(at: Material.time(60)))
        for second in 0..<60 {
            let want = second * 48_000 + 26_400, onset = out[(want - 2400)..<(want + 2400)].firstIndex { $0 > 0.4 }
            #expect(onset.map { abs($0 - want) <= 480 + 24 } == true, "第 \(second) 秒")   // 24：块内自己多出来的
        }
    }
}
