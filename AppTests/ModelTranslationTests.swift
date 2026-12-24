import Contracts
import ExternalRequests
import Foundation
@testable import MacToolkit
import Providers
import Testing
import TranslateCommon

/// 这里不该用到密钥，一被调用就算失败；也免得落到用户的钥匙串上。
private struct NoSecrets: SecretStore {
    func read(_ id: String) async throws(ExternalError) -> Secret { Issue.record("读了密钥"); throw .unauthorized }
    func write(_ secret: Secret, _ id: String) async -> Bool { Issue.record("写了密钥"); return false }
    func delete(_ id: String) async -> Bool { Issue.record("删了密钥"); return false }
    func ids() async -> [String]? { Issue.record("列了密钥"); return nil }
}

/// 只核对接线，规则在包测试里。不发请求。
@MainActor @Suite struct 模型翻译接入 {
    @Test func 正式装配里能添加翻译用的模型_默认关着_开了就有这条路线() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)),
                              dataFolder: folder, permissions: NoPermissions(), focus: FakeDesk().focus, secrets: NoSecrets())
        #expect(app.providers.kinds.filter { $0.uses.contains(.translate) }.map(\.id).contains("model"))
        var draft = ProviderDraft(.model, for: .translate)
        draft.values = [.name: "本机模型", .address: "http://127.0.0.1:11434", .model: "demo"]
        let id = try await app.providers.save(draft)
        let directory = LiveEngineDirectory(catalog: app.center.catalog, host: app.runtime), route = TranslationRoute(engine: "translate.model", service: id.rawValue)
        #expect(app.runtime.admission(of: "translate.model") != nil && !directory.routes.contains { $0.id == route })
        try app.runtime.enable(["translate.model"])
        #expect(directory.routes.contains { $0.id == route && $0.title == "本机模型" } && app.ledger.entries().isEmpty)
    }
}
