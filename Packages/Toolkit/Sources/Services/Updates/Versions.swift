import Foundation

/// 应用的版本号，三段数字。逐段按数字比：`0.10.0` 高于 `0.9.0`。
public struct AppVersion: Hashable, Comparable, Sendable, CustomStringConvertible {
    let parts: [Int]
    /// 只认写得规矩的，写回去一字不差：标签、清单与应用包里的三处要能直接对上。
    public init?(_ text: String) {
        guard let parts = numbers(in: text, count: 3...3), parts.map(String.init).joined(separator: ".") == text else { return nil }
        self.parts = parts
    }
    /// GitHub 标签，如 `v0.3.0`。
    init?(tag: String) { self.init(tag.hasPrefix("v") ? String(tag.dropFirst()) : tag) }
    public var description: String { parts.map(String.init).joined(separator: ".") }
    public static func < (a: Self, b: Self) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}

/// macOS 的版本，可以只写一两段，缺的算 0。
public struct SystemVersion: Hashable, Comparable, Sendable, CustomStringConvertible {
    let parts: [Int]
    public init?(_ text: String) {
        guard let parts = numbers(in: text, count: 1...3) else { return nil }
        self.parts = parts + Array(repeating: 0, count: 3 - parts.count)
    }
    public init(_ version: OperatingSystemVersion) { parts = [version.majorVersion, version.minorVersion, version.patchVersion] }
    /// 末段是 0 就不写：`15.0`、`15.4.1`。
    public var description: String { (parts[2] == 0 ? parts.prefix(2) : parts[...]).map(String.init).joined(separator: ".") }
    public static func < (a: Self, b: Self) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}

/// `Int("+1")` 也读得出，所以先看是不是只有数字。
private func numbers(in text: String, count: ClosedRange<Int>) -> [Int]? {
    let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
    let parts = pieces.compactMap { $0.utf8.allSatisfy { (48...57).contains($0) } ? Int($0) : nil }
    return parts.count == pieces.count && count.contains(parts.count) ? parts : nil
}
