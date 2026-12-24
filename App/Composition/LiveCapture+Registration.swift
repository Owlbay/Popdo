import Contracts
import LiveCapture
import MicrophoneAccess

extension Registration {
    /// 实时采集与它的互斥。全应用一个中心，按 Owner 各发一份门面。
    /// 不登记 `status`：可用性判断在 `onRepeat` 之前，报了占用，再按一次录制键就停不下来。
    static let liveCapture = Registration(services: { app in
        // 麦克风与询问窗按使用者领，占用与说明才记在它名下。
        let context = { [capabilities = app.capabilities] (owner: Owner) in
            capabilities.context(for: owner, manifest: ComponentManifest(id: owner.component, title: "", enabledByDefault: false, actions: [],
                                                                         optional: [Capability.microphone.id, Capability.prompts.id]))
        }
        let center = LiveCaptureCenter(events: app.systemEvents, permissions: app.permissions, preferences: app.vault.preferences("service.liveCapture", version: 1),
                                       microphone: { try? context($0).service(.microphone) }, prompts: { try? context($0).service(.prompts) })
        app.capabilities.register(.liveCapture) { center.service(for: $0) }
        app.liveOccupancy = { center.occupancy.map { .busy($0.component, $0.invocation) } }
    })
}
