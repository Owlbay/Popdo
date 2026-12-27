import Contracts
import Foundation
import Words

/// 全部偏好的唯一存放处，每个 ID 一条，互不影响（PLG-05、8.4 节）。
@MainActor public final class PreferenceVault {
    private struct Envelope: Codable { var version: Int; var payload: Data }
    private let defaults: UserDefaults
    /// 本次启动中解码或迁移失败的项，供插件中心提示「仅重置该项」。
    /// 原数据留在原处；第一次保存新值前先另存，绝不直接覆盖（MOD-04、8.4 节）。
    public private(set) var damaged: Set<ComponentID> = []
    /// - Parameter defaults: 没有默认值：漏传就会读写用户真的偏好。
    public init(defaults: UserDefaults) { self.defaults = defaults }

    /// 组件用 (manifest.id, manifest.settingsVersion)；宿主自己的偏好用 "host.switches"、"host.hotkeys" 等独立 ID。
    public func preferences(_ id: ComponentID, version: Int) -> any Preferences { Item(vault: self, id: id, version: version) }
    /// 有一份读不出来的旧数据另存着。重启后仍可查，直到用户重置。
    public func hasBackup(_ id: ComponentID) -> Bool { defaults.data(forKey: backupKey(id)) != nil }
    /// 有没有可以重置的东西；只看有无，不解码。
    public func hasSaved(_ id: ComponentID) -> Bool { defaults.data(forKey: key(id)) != nil || hasBackup(id) }
    /// 用户确认后才调用。只删该项偏好与它的备份，不动内容与热键。
    /// 组件有实例时要先停用：它手里还有旧值，下次保存会写回来。
    public func reset(_ id: ComponentID) {
        defaults.removeObject(forKey: key(id)); defaults.removeObject(forKey: backupKey(id)); damaged.remove(id)
    }
    private func key(_ id: ComponentID) -> String { "preferences.\(id)" }
    private func backupKey(_ id: ComponentID) -> String { "preferences-backup.\(id)" }
    /// 已有备份时不覆盖：最早那份才是用户的原数据。
    private func backUpIfDamaged(_ id: ComponentID) {
        guard damaged.contains(id) else { return }
        if !hasBackup(id) { defaults.set(defaults.data(forKey: key(id)), forKey: backupKey(id)) }
        damaged.remove(id)
    }

    private final class Item: Preferences {
        let vault: PreferenceVault, id: ComponentID, version: Int
        init(vault: PreferenceVault, id: ComponentID, version: Int) { self.vault = vault; self.id = id; self.version = version }
        func load<V: Decodable>(_ type: V.Type, migrate: (Int, Data) throws -> V) throws(ActionError) -> V? {
            guard let data = vault.defaults.data(forKey: vault.key(id)) else { return nil }
            do {
                let box = try JSONDecoder().decode(Envelope.self, from: data)
                // 来自更新版本的数据不猜，按损坏处理。
                guard box.version <= version else { throw ActionError.stale }
                return box.version == version ? try JSONDecoder().decode(V.self, from: box.payload)
                                              : try migrate(box.version, box.payload)
            } catch {
                vault.damaged.insert(id)
                throw .failed(.internalError, tr("设置无法读取，已暂用默认值"))
            }
        }
        func save<V: Encodable>(_ value: V) throws(ActionError) {
            do {
                let box = Envelope(version: version, payload: try JSONEncoder().encode(value))
                let data = try JSONEncoder().encode(box)
                vault.backUpIfDamaged(id)
                vault.defaults.set(data, forKey: vault.key(id))
            } catch { throw .failed(.internalError, tr("设置没有保存成功")) }
        }
    }
}
