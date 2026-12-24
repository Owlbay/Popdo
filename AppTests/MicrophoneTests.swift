import Contracts
import Foundation
@testable import MacToolkit
import MicrophoneAccess
import Testing

/// 只核对接线，规则在包测试里。不列真实设备，不碰授权。
@MainActor @Suite struct 麦克风接入 {
    @Test func 正式装配里按声明领取_一方占用另一方被拒() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let permissions = NoPermissions()
        let app = Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)),
                              dataFolder: folder, permissions: permissions, plugins: [])
        func service(_ capabilities: Set<CapabilityID>) throws -> any MicrophoneService {
            try app.capabilities.context(for: app.ledger.host, manifest: ComponentManifest(id: "test", title: "", enabledByDefault: true, actions: [], optional: capabilities))
                .service(.microphone)
        }
        #expect(throws: ActionError.missing("service.microphone")) { try service([]) }
        let first = try service([Capability.microphone.id]), second = try service([Capability.microphone.id]), id = InvocationID()
        let hold = try first.acquire(as: "录屏", for: id)
        #expect(throws: ActionError.busy(.host, id)) { try second.acquire(as: "听写", for: InvocationID()) }
        #expect(second.user?.title == "录屏" && app.capabilities.status(Capability.microphone.id) == nil)
        hold.release()
        #expect(second.user == nil && permissions.asked == 0)
    }
}
