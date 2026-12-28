import Contracts

/// 三种样子。卡片与把手是同一扇窗，只差自动上架时要不要自己展开。
enum ShelfStyle: String, Codable, CaseIterable, Sendable {
    case cards, tab, clothesline
    /// 截图收场自动来的图到了就展开。主动放上的不看它，总是展开。
    var opensOnArrival: Bool { self != .tab }
}
enum ShelfCorner: String, Codable, CaseIterable, Sendable { case topLeft, topRight, bottomLeft, bottomRight }
/// 展开后多久自己收起，值是秒数。
enum ShelfTimeout: Int, Codable, CaseIterable, Sendable {
    case five = 5, ten = 10, thirty = 30, never = 0
    var delay: Duration? { self == .never ? nil : .seconds(rawValue) }
}

/// 本组件的全部设置。
struct ShelfSettings: Codable, Equatable, Sendable {
    var style = ShelfStyle.cards, corner = ShelfCorner.bottomRight, timeout = ShelfTimeout.ten
    /// 指针停在屏幕顶边时显示，只对晾衣绳起作用。
    var showsAtTopEdge = true

    init() {}
    /// 逐项读：缺了、坏了的用默认值，不让整份设置作废。
    init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        func read<V: Decodable>(_ key: CodingKeys, _ value: inout V) { if let found = try? box.decode(V.self, forKey: key) { value = found } }
        read(.style, &style); read(.corner, &corner); read(.timeout, &timeout); read(.showsAtTopEdge, &showsAtTopEdge)
    }
    /// 没存过、读不出来都用默认值；读不出来的原数据由宿主另存着。
    @MainActor static func load(from preferences: (any Preferences)?) -> Self { ((try? preferences?.load(Self.self) { _, _ in throw ActionError.stale }) ?? nil) ?? Self() }
}
