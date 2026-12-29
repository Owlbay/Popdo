import Contracts
import Darwin

/// 某个应用菜单里一个带快捷键的项。只有这几样，不留对方的元素引用。
public struct MenuKey: Sendable, Hashable {
    public var title: String
    /// 所在的顶层菜单，如「文件」。子菜单里的项也写顶层的名字。
    public var menu: String
    /// 从顶层菜单到所在子菜单的标题，如「编辑、查找」。
    public var path: [String]
    public var combo: KeyCombo
    /// 带地球仪键。`KeyCombo` 表示不了它，拿 `combo` 去比较之前先看这一位。
    public var usesGlobe: Bool
    /// 读的那一刻能不能用。对方没说的算能用。
    public var isEnabled: Bool
    /// - Parameter path: 不给就是直接在顶层菜单里。
    public init(title: String, menu: String, path: [String]? = nil, combo: KeyCombo, usesGlobe: Bool = false, isEnabled: Bool = true) {
        self.title = title; self.menu = menu; self.path = path ?? [menu]; self.combo = combo; self.usesGlobe = usesGlobe; self.isEnabled = isEnabled
    }
}

public enum MenuReading: Sendable, Equatable {
    /// 按菜单里的次序。`partial`：超了预算、被取消，或有的菜单没读出来。
    case loaded([MenuKey], partial: Bool)
    /// 没有「辅助功能」权限。只查不问，去要权限是调用方的事。
    case needsPermission
    /// 应用不响应、已经退出，或没有菜单栏。
    case unreadable
}

/// 读一个应用的菜单（查快捷键规格第 11 节）。
/// 读子菜单会让对方刷新菜单，所以每调用一次就只读一遍：不重试、不缓存、不订阅。何时读、读几次由调用方决定。
/// 菜单里可能有文档名和网页标题：结果只放在内存里，不写盘、不写日志、不进诊断。
public protocol MenuKeySource: Sendable {
    /// 在后台读，任何线程都可以调用。任务取消后，手上那一次调用结束就返回已读到的部分。
    /// - Parameter budget: 整次读取的上限，规格暂定 1.5 秒。
    func read(app pid: pid_t, within budget: Duration) async -> MenuReading
}
