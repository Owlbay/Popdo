import Contracts

enum SnapMode: String, Codable, Sendable { case off, direct, modifier }
enum SnapModifier: String, Codable, Sendable, CaseIterable { case option, control, shift, command }
/// 按标识排除；路径会变，标识不变。名称只在应用已卸载时显示。
struct ExcludedApp: Codable, Equatable, Sendable { var bundleID: String, name: String }

/// 本组件的全部设置。快捷键与它的总开关不在这里，归宿主。
struct LayoutSettings: Codable, Equatable, Sendable {
    var snap = SnapMode.off
    /// 从菜单重新打开吸附时回到哪种。
    var lastSnap = SnapMode.direct
    var snapModifier = SnapModifier.option
    /// 热区名 → 动作编号或 "none"。只存用户改过的，其余取默认表。
    var zones: [String: String] = [:]
    var seamSnap = false
    var cycleSizes = false
    var smoothMovement = true
    /// 用户填的值，单位是点。用的时候按目标屏截断，见 `Geometry.spacing`。
    var screenMargin = 0, windowGap = 0
    var excluded: [ExcludedApp] = []
    /// 快捷键的总开关已经定过：首次开启时设成了关，或用户自己拨过。之后不再替他改。
    var didSetUpKeys = false

    init() {}
    /// 逐项读，缺了或不认识的用默认值：以后加一项、改一个取值都不会让整份设置作废。
    init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        func read<V: Decodable>(_ key: CodingKeys, _ value: inout V) { if let found = try? box.decode(V.self, forKey: key) { value = found } }
        read(.snap, &snap); read(.lastSnap, &lastSnap); read(.snapModifier, &snapModifier); read(.zones, &zones); read(.seamSnap, &seamSnap)
        read(.cycleSizes, &cycleSizes); read(.smoothMovement, &smoothMovement); read(.screenMargin, &screenMargin); read(.windowGap, &windowGap)
        read(.excluded, &excluded); read(.didSetUpKeys, &didSetUpKeys)
        screenMargin = max(0, screenMargin); windowGap = max(0, windowGap)
    }

    func excludes(_ app: AppIdentity?) -> Bool { app?.bundleID.map { id in excluded.contains { $0.bundleID == id } } ?? false }
    mutating func exclude(_ app: AppIdentity) {
        guard let id = app.bundleID, !excludes(app) else { return }
        excluded.append(ExcludedApp(bundleID: id, name: app.name))
    }

    /// 读不出来时用默认值；原数据由宿主另存着。
    @MainActor static func load(from preferences: (any Preferences)?) -> Self {
        ((try? preferences?.load(Self.self) { _, _ in throw ActionError.stale }) ?? nil) ?? Self()
    }
    /// 设置页与活着的组件都会改，所以每次都从存着的那份改起，不会把对方刚写的冲掉。返回存下来的结果。
    @MainActor @discardableResult static func update(in preferences: (any Preferences)?, _ change: (inout Self) -> Void) -> Self {
        let old = load(from: preferences)
        var new = old
        change(&new)
        if new == old { return old }
        do throws(ActionError) { try preferences?.save(new) } catch { return old }
        return new
    }
}
