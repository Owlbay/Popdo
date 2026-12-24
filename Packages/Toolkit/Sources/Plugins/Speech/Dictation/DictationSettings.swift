import Contracts

/// 听写的偏好。每次开始听写时现读，不缓存，所以设置页改完不用通知活着的实例。
/// 快捷键与按键方式在宿主的绑定里，识别方式在转写的首选里，都不在这里另存。
struct DictationSettings: Codable, Equatable {
    struct Microphone: Codable, Equatable {
        var id: String
        /// 拔掉以后设置页还要叫得出它。
        var name: String
    }
    /// BCP-47，如 `zh-CN`。nil：按系统语言的次序取第一个能在这台电脑上识别的。
    var language: String?
    /// nil：跟随系统。
    var microphone: Microphone?
    var insertsIntoOtherApps = false

    /// 没存过、读不出来都用默认值继续，原数据由宿主留底。
    @MainActor static func load(_ preferences: any Preferences) -> Self {
        (try? preferences.load(Self.self) { _, _ in throw ActionError.stale }) ?? Self()
    }
}
