import Contracts
import ExternalRequests
import Foundation
import Providers
import Synchronization

/// 钥匙串替身，只在内存里。
public final class MemorySecrets: SecretStore {
    private let state = Mutex<(items: [String: String], reads: Int, readable: Bool, writes: Bool, deletes: Bool)>(([:], 0, true, true, true))
    public init() {}
    public var items: [String: String] { state.withLock { $0.items } }
    public var reads: Int { state.withLock { $0.reads } }
    /// 设为假就取不出（也列不出）、存不进、删不掉。
    public var canRead: Bool { get { state.withLock { $0.readable } } set { state.withLock { $0.readable = newValue } } }
    public var canWrite: Bool { get { state.withLock { $0.writes } } set { state.withLock { $0.writes = newValue } } }
    public var canDelete: Bool { get { state.withLock { $0.deletes } } set { state.withLock { $0.deletes = newValue } } }
    public func read(_ id: String) async throws(ExternalError) -> Secret {
        let (value, readable) = state.withLock { $0.reads += 1; return ($0.items[id], $0.readable) }
        guard readable else { throw .noSecret }
        guard let value else { throw .unauthorized }
        return Secret(value)
    }
    public func write(_ secret: Secret, _ id: String) async -> Bool { state.withLock { if $0.writes { $0.items[id] = secret.value }; return $0.writes } }
    public func delete(_ id: String) async -> Bool { state.withLock { if $0.deletes { $0.items[id] = nil }; return $0.deletes } }
    public func ids() async -> [String]? { state.withLock { $0.readable ? Array($0.items.keys) : nil } }
}
/// 偏好替身：真的编成 JSON 再解回来，测试因此看得见落盘的是什么。
@MainActor public final class MemoryPreferences: Preferences {
    public var data: Data?
    /// 设为假就存不下。
    public var canSave = true
    public init(_ data: Data? = nil) { self.data = data }
    public func load<V: Decodable>(_ type: V.Type, migrate: (Int, Data) throws -> V) throws(ActionError) -> V? {
        guard let data else { return nil }
        do { return try JSONDecoder().decode(V.self, from: data) } catch { throw .failed(.internalError, "设置无法读取，已暂用默认值") }
    }
    public func save<V: Encodable>(_ value: V) throws(ActionError) {
        guard canSave, let new = try? JSONEncoder().encode(value) else { throw .failed(.internalError, "设置没有保存成功") }
        data = new
    }
}

extension Bench {
    /// 接上真实的服务配置与发送边界，网络、确认框、偏好与钥匙串是替身。
    @discardableResult public func addProviders(_ supports: ProviderSupport..., preferences: MemoryPreferences = MemoryPreferences(), secrets: MemorySecrets = MemorySecrets(),
                                                transport: FakeTransport, reviewer: FakeReviewer) -> ProviderCenter {
        let providers = ProviderCenter(preferences: preferences, secrets: secrets)
        let center = ExternalCenter(directory: providers.source, transport: transport, reviewer: reviewer, log: { _ in })
        providers.connect(center, as: ledger.host)
        supports.forEach(providers.add)
        capabilities.register(.external) { center.client(for: $0) }
        capabilities.register(.providers) { _ in providers }
        return providers
    }
}
