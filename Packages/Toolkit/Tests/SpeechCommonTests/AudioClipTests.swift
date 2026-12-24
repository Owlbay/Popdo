import Foundation
import SpeechCommon
import Testing

@Suite("录音片段") struct AudioClipTests {
    @Test("WAV 头写明 16 kHz 单声道 16 位，样本原样跟在后面") func wav() {
        let data = AudioClip(samples: [1, -2, .max]).wav()
        #expect(data.count == 44 + 6)
        func text(_ range: Range<Int>) -> String { String(decoding: data[range], as: UTF8.self) }
        func number(_ at: Int, _ bytes: Int) -> Int { (0..<bytes).reduce(0) { $0 | Int(data[at + $1]) << (8 * $1) } }
        #expect(text(0..<4) == "RIFF" && text(8..<16) == "WAVEfmt " && text(36..<40) == "data")
        #expect(number(4, 4) == 36 + 6 && number(16, 4) == 16 && number(20, 2) == 1 && number(22, 2) == 1)
        #expect(number(24, 4) == 16_000 && number(28, 4) == 32_000 && number(32, 2) == 2 && number(34, 2) == 16 && number(40, 4) == 6)
        #expect(Array(data[44...]) == [1, 0, 0xFE, 0xFF, 0xFF, 0x7F])
    }
    @Test("时长与峰值；没有样本时都是零") func measures() {
        #expect(AudioClip(samples: Array(repeating: 0, count: 24_000)).duration == .milliseconds(1500))
        #expect(AudioClip(samples: [100, .min, 5]).peak == 1)
        #expect(AudioClip(samples: []).peak == 0 && AudioClip(samples: []).duration == .zero && AudioClip(samples: []).wav().count == 44)
        #expect(AudioClip.maximumSamples * 2 == 1_440_000)
    }
}
