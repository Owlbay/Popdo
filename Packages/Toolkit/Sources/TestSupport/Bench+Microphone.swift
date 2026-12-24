import Contracts
import MicrophoneAccess

extension Bench {
    /// 登记真实的麦克风协调服务，设备名单由测试给。要扮演另一个占用者，用返回值的 `service(for:)` 占一次。
    @discardableResult
    public func addMicrophone(_ devices: @escaping () -> [MicrophoneDevice] = { [] }) -> MicrophoneCenter {
        let center = MicrophoneCenter(reveal: { [weak router] in router?.control(.reveal, session: $0) }, devices: devices)
        capabilities.register(.microphone) { center.service(for: $0) }
        return center
    }
}
