import Contracts
import Foundation
@testable import MacToolkit
import Providers
import SpeechCommon
import Testing

/// 只核对接线，规则在包测试里。不发请求，不碰麦克风与授权。
@MainActor @Suite struct 外接转写接入 {
    @Test func 正式装配里能添加两种转写服务_听写领得到() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let permissions = NoPermissions()
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)),
                              dataFolder: folder, permissions: permissions)
        #expect(app.providers.kinds.filter { $0.uses.contains(.transcribe) }.map(\.id) == ["model", "whisper.cpp"])
        let manifest = try #require(app.center.catalog.component("speech.dictation"))
        let transcription = try app.capabilities.context(for: app.ledger.host, manifest: manifest).service(.clipTranscription)
        #expect(transcription.choice == .system && transcription.services.isEmpty && permissions.asked == 0 && app.ledger.entries().isEmpty)
    }
}
