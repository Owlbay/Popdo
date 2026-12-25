import Contracts
import ExternalRequests
import Foundation
@testable import MacToolkit
import Providers
import Testing
import TranslateCommon

/// 只写，不取：这里不该用到密钥；也免得落到用户的钥匙串上。
private struct WriteOnlySecrets: SecretStore {
    func read(_ id: String) async throws(ExternalError) -> Secret { Issue.record("读了密钥"); throw .unauthorized }
    func write(_ secret: Secret, _ id: String) async -> Bool { true }
    func delete(_ id: String) async -> Bool { true }
    func ids() async -> [String]? { [] }
}

/// 只核对接线，规则在包测试里。不发请求。
@MainActor @Suite struct 翻译接口接入 {
    @Test(arguments: [(ProviderKind.deepL, "demo:fx"), (.youdao, "demo-secret"), (.google, "demo-secret"), (.azure, "demo-secret"), (.niutrans, "demo-secret"), (.libreTranslate, nil)] as [(ProviderKind, String?)]) func 正式装配里能添加_默认关着_开了就有这条路线(_ kind: ProviderKind, _ key: String?) async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)),
                              dataFolder: folder, permissions: NoPermissions(), focus: FakeDesk().focus, secrets: WriteOnlySecrets())
        #expect(app.providers.kinds.first { $0.id == kind.id }?.uses == [.translate])
        var draft = ProviderDraft(kind, for: .translate)
        draft.secret = key.map { Secret($0) }
        if kind.fields.contains(where: { $0.id == .account }) { draft.values[.account] = "demo-app" }
        if kind.id == ProviderKind.libreTranslate.id { draft.values[.address] = "http://localhost:5001" }
        let id = try await app.providers.save(draft)
        let directory = LiveEngineDirectory(catalog: app.center.catalog, host: app.runtime), route = TranslationRoute(engine: "translate.api", service: id.rawValue)
        #expect(app.runtime.admission(of: "translate.api") != nil && !directory.routes.contains { $0.id == route })
        try app.runtime.enable(["translate.api"])
        #expect(directory.routes.contains { $0.id == route && $0.title == kind.title } && app.ledger.entries().isEmpty)
    }
}
