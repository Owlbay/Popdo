import AVFoundation
import Contracts
import Words

/// 全应用唯一的一份占用记录。按 Owner 各发一份门面，在 App 的 `Microphone+Registration.swift` 里登记。
@MainActor public final class MicrophoneCenter {
    private let show: (InvocationID) -> Void, listDevices: () -> [MicrophoneDevice]
    private var last: (user: MicrophoneUser, resource: UUID, ledger: Ledger)?

    /// - Parameter reveal: 让某个会话回到自己的界面，由命令中心接上。
    public init(reveal: @escaping (InvocationID) -> Void, devices: @escaping () -> [MicrophoneDevice] = MicrophoneCenter.systemDevices) {
        show = reveal; listDevices = devices
    }
    public func service(for owner: Owner) -> any MicrophoneService { Service(center: self, owner: owner) }

    /// 是否还占着只以账本为准，不另存一份状态：释放可能来自任意线程或 deinit，也可能被共享给别人。
    private var user: MicrophoneUser? {
        guard let last, last.ledger.entries().contains(where: { $0.id == last.resource }) else { return nil }
        return last.user
    }

    private final class Service: MicrophoneService {
        let center: MicrophoneCenter, owner: Owner
        init(center: MicrophoneCenter, owner: Owner) { self.center = center; self.owner = owner }

        func acquire(as title: String, for session: InvocationID) throws(ActionError) -> Hold {
            try owner.checkActive()
            if let user { throw .busy(user.component, user.session) }
            let hold = owner.ledger.hold(label: tr("麦克风"), for: owner)
            center.last = (MicrophoneUser(component: owner.component, session: session, title: title), hold.resource, owner.ledger)
            return hold
        }
        var user: MicrophoneUser? { center.user }
        func reveal(_ user: MicrophoneUser) { if owner.isActive, user == center.user { center.show(user.session) } }
        var devices: [MicrophoneDevice] { center.listDevices() }
    }

    /// 只读名单，不打开设备。
    public nonisolated static func systemDevices() -> [MicrophoneDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
            .map { MicrophoneDevice(id: $0.uniqueID, name: $0.localizedName) }
    }
}
