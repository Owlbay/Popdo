import Foundation

/// 应用里留的路标（`log stream --style ndjson` 的一行）。时刻与 `mach_absolute_time` 是同一把钟，实测相差几微秒。
public struct Signpost: Sendable, Equatable {
    public static let subsystem = "local.mactoolkit.app", category = "stage"
    /// 菜单栏图标可用；一段唤起的起止。
    public static let menuReady = "menuReady", wake = "wake"
    public var name: String, type: String, pid: Int32, time: UInt64

    public init(name: String, type: String, pid: Int32, time: UInt64) { self.name = name; self.type = type; self.pid = pid; self.time = time }
    public init?(line: String) {
        struct Event: Decodable { var signpostName, signpostType: String; var processID: Int32; var machTimestamp: UInt64 }
        guard line.hasPrefix("{"), let event = try? JSONDecoder().decode(Event.self, from: Data(line.utf8)) else { return nil }
        self.init(name: event.signpostName, type: event.signpostType, pid: event.processID, time: event.machTimestamp)
    }
}
