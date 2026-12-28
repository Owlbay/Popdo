import AppKit
import CoreGraphics

/// 系统里装着的一个拦截器。
struct ListedTap: Equatable, Sendable {
    var pid: Int32
    /// 能改写事件，不是只看着。
    var canChange = true
    var isOn = true, takesScroll = true
}
/// 系统的拦截器清单与应用名称，只读。测试换成自己的。
@MainActor protocol ScrollTapList {
    func taps() -> [ListedTap]
    /// 这个进程作为应用叫什么；不是应用的为 nil。
    func name(of pid: Int32) -> String?
}
extension ScrollTapList {
    /// 别的进程、可改写、开着、收滚轮的，照清单的先后，同名只算一个。清单说不出它们实际改没改。
    /// 没有应用名称的多半是系统进程，不报。
    func rivals() -> [String] {
        var names: [String] = []
        for tap in taps() where tap.pid != getpid() && tap.canChange && tap.isOn && tap.takesScroll {
            if let name = name(of: tap.pid), !name.isEmpty, !names.contains(name) { names.append(name) }
        }
        return names
    }
}

struct SystemTapList: ScrollTapList {
    func taps() -> [ListedTap] {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0 else { return [] }
        var list = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
        guard CGGetEventTapList(count, &list, &count) == .success else { return [] }
        return list.prefix(Int(count)).map { tap in
            ListedTap(pid: tap.tappingProcess, canChange: tap.options == .defaultTap, isOn: tap.enabled,
                      takesScroll: tap.eventsOfInterest & (1 << CGEventMask(CGEventType.scrollWheel.rawValue)) != 0)
        }
    }
    func name(of pid: Int32) -> String? { NSRunningApplication(processIdentifier: pid)?.localizedName }
}
