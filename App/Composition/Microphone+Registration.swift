import Contracts
import MicrophoneAccess

extension Registration {
    /// 麦克风占用协调，听写与有麦录屏共用。
    /// 不登记 `status`：可用性判断在 `onRepeat` 之前，报了占用，再按一次听写键就停不下来。
    static let microphone = Registration(services: { app in
        let center = MicrophoneCenter(reveal: { [weak commands = app.center] in commands?.control(.reveal, session: $0) })
        app.capabilities.register(.microphone) { center.service(for: $0) }
    })
}
