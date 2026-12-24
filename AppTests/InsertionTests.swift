import Contracts
import Foundation
@testable import MacToolkit
import SpeechCommon
import SpeechInsert
import Testing

/// 只核对接线，规则在包测试里。不取凭据，所以不读任何应用，也不碰授权。
@MainActor @Suite struct 插入接入 {
    @Test func 正式装配里听写领得到插入能力_领取时不请求权限() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let permissions = NoPermissions()
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)),
                              dataFolder: folder, permissions: permissions)
        Registration.speechInsert.services(app)      // 测试里的构造换成了替身，这里要核对的是正式的那一份
        let manifest = try #require(app.center.catalog.component("speech.dictation"))
        let insertion = try app.capabilities.context(for: app.ledger.host, manifest: manifest).service(.textInsertion)
        #expect(insertion is SystemTextInsertion && permissions.asked == 0 && app.ledger.entries().isEmpty)
    }
}
