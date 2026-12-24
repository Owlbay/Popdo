import AppKit
import Contracts
import notify

/// 内存、发热与磁盘。全部等系统通知，不轮询；首个订阅者到来才注册，最后一个离开就全部撤掉。
@MainActor public final class SystemPressure: PressureSource {
    private let local: NotificationCenter, workspace: NotificationCenter, lowDisk: String
    private let thermal: () -> ProcessInfo.ThermalState, isMemoryTightNow: () -> Bool
    private let signal = ChangeSignal()
    private var observers = 0
    private var tokens: [(NotificationCenter, any NSObjectProtocol)] = [], diskToken = NOTIFY_TOKEN_INVALID
    private var memory: (any DispatchSourceMemoryPressure)?
    private var isMemoryTight = false
    var isListening: Bool { memory != nil }

    public convenience init() {
        self.init(local: .default, workspace: NSWorkspace.shared.notificationCenter, lowDisk: kNotifyVFSLowDiskSpace,
                  thermal: { ProcessInfo.processInfo.thermalState }, isMemoryTightNow: Self.readMemoryLevel)
    }
    /// 测试传入自己的通知中心与读数。
    init(local: NotificationCenter, workspace: NotificationCenter, lowDisk: String,
         thermal: @escaping () -> ProcessInfo.ThermalState, isMemoryTightNow: @escaping () -> Bool) {
        self.local = local; self.workspace = workspace; self.lowDisk = lowDisk
        self.thermal = thermal; self.isMemoryTightNow = isMemoryTightNow
    }

    public var tight: Set<Pressure> {
        var tight: Set<Pressure> = isMemoryTight ? [.memory] : []
        if [.serious, .critical].contains(thermal()) { tight.insert(.thermal) }
        return tight
    }

    public func observe(_ body: @escaping @MainActor () -> Void) -> Subscription {
        let inner = signal.observe(body)
        observers += 1
        if observers == 1 { startListening() }
        return Subscription { [weak self] in
            inner.cancel()
            guard let self else { return }
            observers -= 1
            if observers == 0 { stopListening() }
        }
    }

    private func startListening() {
        _ = thermal()   // 系统要求：注册发热通知之前得先读一次，否则收不到
        isMemoryTight = isMemoryTightNow()
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { if let self, let level = self.memory?.data { self.memoryChanged(isTight: level != .normal) } }
        }
        source.activate()
        memory = source
        // 切换应用时顺带看一眼磁盘：腾空间多半是在访达里做的，没有「空间又够了」的通知可等。
        let sources = [(local, ProcessInfo.thermalStateDidChangeNotification), (workspace, NSWorkspace.didActivateApplicationNotification)]
        tokens = sources.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.signal.send() } })
        }
        notify_register_dispatch(lowDisk, &diskToken, .main) { [weak self] _ in MainActor.assumeIsolated { self?.signal.send() } }
    }
    private func stopListening() {
        memory?.cancel(); memory = nil
        tokens.forEach { $0.0.removeObserver($0.1) }
        tokens = []
        notify_cancel(diskToken)
        diskToken = NOTIFY_TOKEN_INVALID
    }
    func memoryChanged(isTight: Bool) { isMemoryTight = isTight; signal.send() }

    /// 内存压力只在变化时通知，开始监听时已经紧张就得自己问一次。
    /// 未公开依赖：这个键没有文档，读不到时按不紧张处理，等下一次通知。
    private static func readMemoryLevel() -> Bool {
        var level: Int32 = 1, size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 && level > 1
    }

    public nonisolated func freeSpace(at folder: URL, purgeable: Bool) -> Int64? {
        let values = try? existing(folder).resourceValues(forKeys: [purgeable ? .volumeAvailableCapacityForImportantUsageKey : .volumeAvailableCapacityKey])
        let plain = values?.volumeAvailableCapacity.map(Int64.init)
        // 外置盘、网络卷不支持这一项，报 0，不能当成满了。
        return purgeable ? values?.volumeAvailableCapacityForImportantUsage.flatMap { $0 > 0 ? $0 : nil } : plain
    }
    public nonisolated func volume(of folder: URL) -> String? {
        (try? existing(folder).resourceValues(forKeys: [.volumeURLKey]))?.volume?.path
    }
    /// 目标文件夹可能还没建，往上找到第一个存在的。
    private nonisolated func existing(_ folder: URL) -> URL {
        var place = folder.absoluteURL.standardizedFileURL
        while !FileManager.default.fileExists(atPath: place.path), place.pathComponents.count > 1 { place.deleteLastPathComponent() }
        place.removeAllCachedResourceValues()
        return place
    }
}
