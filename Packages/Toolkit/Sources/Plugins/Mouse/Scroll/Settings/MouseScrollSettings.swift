import Contracts

/// 不调整的应用。按标识认；没有标识的按可执行文件的路径认。名称只在应用已卸载时显示。
struct ExcludedApp: Codable, Equatable, Sendable {
    var bundleID: String?
    var path: String?
    var name: String

    /// 认它靠什么。两样都没有的（手改过的数据）退到名称。
    var key: String { bundleID ?? path ?? name }
}

/// 本组件的全部设置。快捷键归宿主，不在这里。
struct MouseScrollSettings: Codable, Equatable, Sendable {
    static let speeds = 0.5...4.0, durations = 0.15...0.8, usualSpeed = 1.5, usualDuration = 0.4

    var flips = false, smooths = false
    /// 一格放大几倍；多少秒走完。只对平滑起作用。
    var speed = Self.usualSpeed, duration = Self.usualDuration
    var excluded: [ExcludedApp] = []
    /// 用户从菜单或设置页按的暂停，不动上面两个开关。
    var isPaused = false
    /// 首次打开时那一问答过了。
    var wasAsked = false
    /// 连着几次没有正常退出。
    var crashes = 0

    init() {}
    /// 逐项读：缺了、坏了的用默认值，超出范围的夹回来，不让整份设置作废。
    init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        func read<V: Decodable>(_ key: CodingKeys, _ value: inout V) { if let found = try? box.decode(V.self, forKey: key) { value = found } }
        read(.flips, &flips); read(.smooths, &smooths); read(.speed, &speed); read(.duration, &duration)
        read(.excluded, &excluded); read(.isPaused, &isPaused); read(.wasAsked, &wasAsked); read(.crashes, &crashes)
        speed = Self.fit(speed: speed); duration = Self.fit(duration: duration); crashes = max(0, crashes)
    }
    /// 超出范围的夹回来，不是有限数的用默认值。
    static func fit(speed: Double) -> Double { fit(speed, speeds, usualSpeed) }
    static func fit(duration: Double) -> Double { fit(duration, durations, usualDuration) }
    private static func fit(_ value: Double, _ range: ClosedRange<Double>, _ usual: Double) -> Double { value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : usual }

    /// 程序坞与本应用自己不能加；已经在名单里的不再多一行。
    mutating func exclude(_ app: ExcludedApp, own: String?) {
        guard app.bundleID != "com.apple.dock", app.bundleID == nil || app.bundleID != own, !excluded.contains(where: { $0.key == app.key }) else { return }
        excluded.append(app)
    }

    /// 两项都关着就没有事可做。
    var hasWork: Bool { flips || smooths }

    /// 没存过、读不出来都是 nil；读不出来的原数据由宿主另存着。
    @MainActor static func saved(in preferences: (any Preferences)?) -> Self? { (try? preferences?.load(Self.self) { _, _ in throw ActionError.stale }) ?? nil }
    @MainActor static func load(from preferences: (any Preferences)?) -> Self { saved(in: preferences) ?? Self() }
    /// 设置页与活着的组件都会改，所以每次都从存着的那份改起，不会把对方刚写的冲掉。
    /// - Returns: 存下来的结果；没存成为 nil。
    @MainActor @discardableResult static func update(in preferences: (any Preferences)?, _ change: (inout Self) -> Void) -> Self? {
        let old = saved(in: preferences)
        var new = old ?? Self()
        change(&new)
        if new == old { return new }
        guard let preferences else { return nil }
        do throws(ActionError) { try preferences.save(new) } catch { return nil }
        return new
    }
}
