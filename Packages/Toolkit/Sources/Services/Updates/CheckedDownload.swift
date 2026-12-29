import CryptoKit
import Foundation
import Synchronization

/// 事先知道大小与 SHA-256 的一个文件：边收边写边算，对不上就不要。
public struct CheckedDownload: Equatable, Sendable {
    /// `size` 是字节数，要大于零；`sha256` 是 32 个字节，不是十六进制的文字。
    public let url: URL, size: Int, sha256: Data
    public init(url: URL, size: Int, sha256: Data) { self.url = url; self.size = size; self.sha256 = sha256 }

    /// 收到 `place`，没有网络时不等。返回时文件已经核对过；抛错或取消时不留文件。
    /// 超长抛 `UpdateError.tooLarge`，偏短或内容不同抛 `.wrongArchive`，网络与写文件的错照原样抛。
    /// - Parameters:
    ///   - place: 所在的目录要先建好。这里已经有文件就抛错，原来的不动。
    ///   - progress: 收到百分之几，只在数字变大时调用，不在主线程。
    @concurrent public func fetch(to place: URL, over transport: any UpdateTransport, progress: @escaping @Sendable (Int) -> Void) async throws {
        try Data().write(to: place, options: .withoutOverwriting)
        do { try await receive(into: place, transport, progress) } catch {
            try? FileManager.default.removeItem(at: place)
            throw error
        }
    }
    private func receive(into place: URL, _ transport: any UpdateTransport, _ progress: @escaping @Sendable (Int) -> Void) async throws {
        let file = try FileHandle(forWritingTo: place), tally = Tally(), size = size
        defer { try? file.close() }
        try await transport.get(url, limit: size, waitsForNetwork: false) { data in
            try file.write(contentsOf: data)
            if let percent = tally.add(data, of: size) { progress(percent) }
        }
        guard tally.matches(self) else { throw UpdateError.wrongArchive }
    }

    /// 收了多少、算到哪、报过百分之几。
    private final class Tally: Sendable {
        private let state = Mutex((hash: SHA256(), count: 0, percent: 0))
        /// 百分数变大了才给。
        func add(_ data: Data, of size: Int) -> Int? {
            state.withLock { state in
                state.hash.update(data: data); state.count += data.count
                let percent = Int(Double(state.count) / Double(size) * 100)
                guard percent > state.percent else { return nil }
                state.percent = percent
                return percent
            }
        }
        func matches(_ expected: CheckedDownload) -> Bool { state.withLock { $0.count == expected.size && Data($0.hash.finalize()) == expected.sha256 } }
    }
}
