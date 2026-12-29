import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import Updates

@Suite(.timeLimit(.minutes(1))) struct 边收边核对 {
    private static let url = URL(string: "https://github.com/Owlbay/Popdo/releases/download/x/data.bin")!
    /// 假的出口每次给 1000 字节，所以这一份每个百分点要收十几次。
    private static let good = Data((0..<1_234_567).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    private let transport = FakeTransport(), scratch: Scratch, place: URL
    private let download = CheckedDownload(url: url, size: good.count, sha256: Data(SHA256.hash(data: good)))
    init() throws { scratch = try Scratch(); place = scratch.url.appending(path: "data.bin") }

    private var files: [String] { get throws { try FileManager.default.contentsOfDirectory(atPath: scratch.url.path) } }

    @Test func 对的原样写下_进度不重复不倒退() async throws {
        transport[Self.url] = .data(Self.good)
        let seen = Mutex<[Int]>([])
        try await download.fetch(to: place, over: transport) { percent in seen.withLock { $0.append(percent) } }
        #expect(try Data(contentsOf: place) == Self.good)
        #expect(seen.withLock { $0 } == Array(1...100))
        #expect(transport.asked == [Self.url] && transport.waited == [false])
    }
    @Test func 内容不对_超长_偏短都抛错_不留文件() async throws {
        var changed = Self.good
        changed[changed.count / 2] ^= 1
        for (served, expected, what) in [(changed, UpdateError.wrongArchive, "差一个字节"), (Self.good + Data([0]), .tooLarge, "多一个字节"),
                                         (Self.good.dropLast(), .wrongArchive, "少一个字节"), (Data(), .wrongArchive, "空的")] {
            transport[Self.url] = .data(Data(served))
            await #expect(throws: expected, "\(what)") { try await download.fetch(to: place, over: transport) { _ in } }
            #expect(try files.isEmpty, "\(what)")
        }
    }
    @Test func 中途取消_不留文件() async throws {
        transport[Self.url] = .hang
        let task = Task { try await download.fetch(to: place, over: transport) { _ in } }
        #expect(await waits { !transport.asked.isEmpty })
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try files.isEmpty)
    }
    @Test func 已经有文件就不下载_原来的不动() async throws {
        transport[Self.url] = .data(Self.good)
        try Data("原来的".utf8).write(to: place)
        await #expect(throws: CocoaError.self) { try await download.fetch(to: place, over: transport) { _ in } }
        #expect(try Data(contentsOf: place) == Data("原来的".utf8) && transport.asked.isEmpty)
    }
}
