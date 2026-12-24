import Contracts
import Foundation
@testable import MacToolkit
import Testing

@MainActor @Suite struct 后台退让接入 {
    @Test func 每种暂缓原因一句短句() {
        #expect(DeferralReason.allCases.map(\.text) == ["录屏结束后继续", "长截图结束后继续", "内存紧张，稍后继续", "磁盘空间不足，稍后继续", "电脑发热，稍后继续", "正在处理别的，稍后继续"])
    }

    /// 走应用自己的登记，接的是真实的系统压力。
    @Test func 组件领得到_录屏让后台停下_做完账上归零() async throws {
        let app = Composition(shell: RecordingShell(), defaults: .fresh, dataFolder: .temporaryDirectory.appending(path: UUID().uuidString), permissions: NoPermissions())
        let manifest = ComponentManifest(id: "test.work", title: "测试", enabledByDefault: true, actions: [], optional: [Capability.workload.id])
        let work = try app.capabilities.context(for: app.ledger.host, manifest: manifest).service(.workload)
        let video = try work.begin("录屏", .recording), scan = try work.begin("初扫", .background, writingTo: .temporaryDirectory)
        #expect(scan.state == .deferred(.recording))
        let frame = try video.offer(.videoFrames, bytes: 1)
        #expect(frame != nil && app.ledger.entries().count == 3)
        frame?.release(); video.finish(); scan.finish()
        #expect(app.ledger.entries().isEmpty)
    }
}
