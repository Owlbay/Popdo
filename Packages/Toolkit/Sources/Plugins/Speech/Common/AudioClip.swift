import Foundation

/// 一段录音：16 kHz、单声道、16 位。只在内存里，任何路径都不写盘（MIC-04）。
public struct AudioClip: Sendable, Equatable {
    public static let sampleRate = 16_000
    /// 最长 45 秒（MIC-03）。
    public static let maximumSamples = 45 * sampleRate
    public let samples: [Int16]
    public init(samples: [Int16]) { self.samples = samples }

    public var duration: Duration { .milliseconds(samples.count * 1000 / Self.sampleRate) }
    /// 0…1，最响的一个样本。
    public var peak: Double { Double(samples.lazy.map(\.magnitude).max() ?? 0) / 32768 }
    /// 44 字节头加样本。文件名由发送方另给，不含路径与设备名。
    public func wav() -> Data {
        var data = Data(capacity: 44 + samples.count * 2)
        func put(_ text: String) { data.append(contentsOf: text.utf8) }
        func put<N: FixedWidthInteger>(_ number: N) { withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) } }
        let size = UInt32(samples.count * 2), rate = UInt32(Self.sampleRate)
        put("RIFF"); put(size + 36); put("WAVE")
        put("fmt "); put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(rate); put(rate * 2); put(UInt16(2)); put(UInt16(16))
        put("data"); put(size)
        samples.forEach { put($0) }
        return data
    }
}
