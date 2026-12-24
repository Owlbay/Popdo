import Contracts
import LiveCapture
import MicrophoneAccess

extension Registration {
    /// 实时采集与它的互斥。全应用一个中心，按 Owner 各发一份门面。
    /// 不登记 `status`：可用性判断在 `onRepeat` 之前，报了占用，再按一次录制键就停不下来。
    static let liveCapture = Registration(services: { app in
        serve(app) { LiveCaptureCenter(events: app.systemEvents, permissions: app.permissions, preferences: app.vault.preferences("service.liveCapture", version: 1), microphone: $0, prompts: $1) }
    })
    /// 造中心的那一步单独交进来：测试只换掉画面从哪来，与麦克风、询问窗的接线照用这一份。
    static func serve(_ app: Composition, _ make: (_ microphone: @escaping (Owner) -> (any MicrophoneService)?, _ prompts: @escaping (Owner) -> (any Prompts)?) -> LiveCaptureCenter) {
        // 麦克风与询问窗按使用者领，占用与说明才记在它名下。
        let context = { [capabilities = app.capabilities] (owner: Owner) in
            capabilities.context(for: owner, manifest: ComponentManifest(id: owner.component, title: "", enabledByDefault: false, actions: [],
                                                                         optional: [Capability.microphone.id, Capability.prompts.id]))
        }
        let center = make({ try? context($0).service(.microphone) }, { try? context($0).service(.prompts) })
        app.capabilities.register(.liveCapture) { center.service(for: $0) }
        app.liveOccupancy = { center.occupancy.map { .busy($0.component, $0.invocation) } }
    }
}
