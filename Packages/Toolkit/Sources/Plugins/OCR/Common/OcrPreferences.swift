import Contracts

/// 组件只读不写，每次开窗、取字之前读一次；写入只在设置页，重置因此不会被手里的旧值盖回来。
public struct OcrPreferences: Codable, Sendable, Equatable {
    public enum CopyStyle: String, Codable, Sendable, CaseIterable { case keepLines, mergeParagraphs }
    /// 「复制时」。
    public var copyStyle = CopyStyle.keepLines
    public init() {}
    public init(from decoder: any Decoder) throws {
        copyStyle = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(CopyStyle.self, forKey: .copyStyle) ?? .keepLines
    }
    /// 读不出来就用默认值，提示与重置由功能页统一做。
    @MainActor public static func load(from preferences: (any Preferences)?) -> Self {
        (try? preferences?.load(Self.self) { _, _ in Self() }) ?? Self()
    }
}
