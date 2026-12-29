import Foundation

/// 工具栏等处把内容交给别的组件。组件之间唯一的通路。
@MainActor public protocol ActionHandoff: AnyObject {
    /// 可用动作可能变了：工具栏收到后重新调用 `actions`。
    var changes: ChangeSignal { get }
    /// 当前可用、允许该入口、接受该内容的动作，按首层、顺序排好；不含调用方自己的动作。
    /// 只想复用屏幕位置时传 `.empty` 加 target，此时只返回 `usesTarget` 的动作。
    func actions(at entry: EntryID, for kind: Content.Kind, target: ScreenTarget?) -> [ActionDescriptor]
    /// 一次性动作等到终态。持续动作（`controls` 非空）等到**真正开始**，即接收方首次 `report`，随即返回 `.empty`；
    /// 在那之前取消预览、拒绝权限或目标失效，都原样抛给发起方，它的选区或画布因此还在（CAP-05、XFR-03）。
    /// 返回时接收方已有自己的引用，发起方可立即释放、关闭来源；发起方被停用不会取消对方的工作。
    /// - Parameter version: 来自可继续修改的画布时传当前版本，接收方是否跟随由它自己的描述决定。
    @discardableResult
    func perform(_ action: ActionID, at entry: EntryID, input: Content, version: ContentVersion?,
                 target: ScreenTarget?) async throws(ActionError) -> Content
}

/// 显式剪贴板读写，没有监听接口。
@MainActor public protocol Clipboard: AnyObject {
    /// 先备好全部表示再一次写入。图像只写由合成像素编码出的表示。
    func write(_ content: Content) async throws(ActionError)
    /// 读取当前内容一次。空或类型不符抛 `.failed(.clipboard, …)`，不回退到历史。
    func read(_ kinds: Set<Content.Kind>) async throws(ActionError) -> Content
}

/// 从文件面板选来的一张图。
public struct PickedImage: Sendable {
    public var image: ImageRef
    /// 带扩展名、不带路径，如「收据.png」。只用来显示。
    public var name: String
    public init(image: ImageRef, name: String) { self.image = image; self.name = name }
}
/// 图片文件的打开与保存，含系统面板。面板开着时 Task 被取消，必须收起面板并抛 `.cancelled`，
/// 否则停用组件会被面板拖成「释放失败」。
@MainActor public protocol ImageFiles: AnyObject {
    /// 用户取消抛 `.cancelled`。
    func pick() async throws(ActionError) -> ImageRef
    /// 同上，另带回文件名。要在窗口标题里写出是哪张图时用它。
    func pickNamed() async throws(ActionError) -> PickedImage
    func load(_ file: FileRef) async throws(ActionError) -> ImageRef
    /// PNG。重名由系统面板确认；先写临时文件再替换，取消或失败都不留半成品、不破坏已有文件。
    func save(_ image: ImageRef, suggestedName: String) async throws(ActionError) -> FileRef
    /// 同上，另在用户选定位置、开始写文件前通知一次。发起方要关掉来源时据此区分：
    /// 面板还开着就取消；已经选定就让它写完，否则用户明确要存的内容会不声不响地丢掉。
    func save(_ image: ImageRef, suggestedName: String, onChosen: @escaping @MainActor () -> Void) async throws(ActionError) -> FileRef
}

extension ImageFiles {
    /// 只会 `pick()` 的替身不知道文件名，给空的。
    public func pickNamed() async throws(ActionError) -> PickedImage { PickedImage(image: try await pick(), name: "") }
}

/// 已按组件隔离的偏好。每个组件一个 Codable 值，版本号取清单的 settingsVersion。
@MainActor public protocol Preferences: AnyObject {
    /// 没有存过返回 nil。版本较旧时调用 migrate（收到旧版本号与原始数据）；
    /// 解码或迁移失败时抛错，由调用方先用默认值继续工作。
    func load<V: Decodable>(_ type: V.Type, migrate: (Int, Data) throws -> V) throws(ActionError) -> V?
    /// 读取失败过的项在首次保存前先另存一份原数据，不会被新值覆盖。先 `load` 再 `save`。
    func save<V: Encodable>(_ value: V) throws(ActionError)
}

/// 权限。只有宿主和共享服务使用，不发给组件：组件只会收到 `.needsPermission`。
@MainActor public protocol PermissionAccess: AnyObject {
    /// 不弹窗。
    func isGranted(_ permission: Permission) -> Bool
    /// 先用 reason 解释用途，再向系统请求，返回是否已授予。只在真正执行动作时调用。
    /// Task 取消时收起自己的说明窗并返回 false；系统自己的弹窗收不掉，路由不会等它。
    func request(_ permission: Permission, reason: String) async -> Bool
    func openSettings(_ permission: Permission)
    /// 是否已向用户请求过。不弹窗；为真而 `isGranted` 为假，即问过仍没给。
    func wasAsked(_ permission: Permission) -> Bool
}
extension PermissionAccess {
    public func wasAsked(_ permission: Permission) -> Bool { false }
}

public enum SystemEvent: Sendable, Equatable { case locked, unlocked, willSleep, didWake, displaysChanged }
/// 有订阅者时才向系统监听；用 `Subscription(onEnd:)` 计数，最后一个结束时撤掉。
@MainActor public protocol SystemEvents: AnyObject {
    func observe(_ body: @escaping @MainActor (SystemEvent) -> Void) -> Subscription
}

/// 别的应用里选中的文字。
@MainActor public protocol SelectedTextSource: AnyObject {
    /// 读前台应用里选中的文字一次，去掉首尾空白。没选中、读不到、没权限、安全输入开着、超时、前台就是本应用：都返回 nil。
    /// 同时只跑一次，上一次没结束时再调直接返回 nil。
    func read() async -> String?
}
/// 取词借用通用剪贴板的起止。记录剪贴板的组件据此跳过这一段。
@MainActor public protocol ClipboardBorrow: AnyObject {
    /// 从模拟复制之前到还原完成（或放弃还原）为真。
    var isBorrowed: Bool { get }
    /// 借用结束时调用，此时 `isBorrowed` 已为假。`restored` 是还原后的计数；没还原（中途别人又写了剪贴板）为 nil。
    func observe(_ body: @escaping @MainActor (_ restored: Int?) -> Void) -> Subscription
}

/// 截屏期间的临时隐藏。浮窗的实际可见性 = 用户想显示 且 未因锁屏隐藏 且 幕布未拉上。
/// 收场时没有「恢复」动作，也就不会覆盖用户期间的隐藏、关闭或锁屏（CAP-01、PIN-04）。
@MainActor public final class Curtain {
    public let changes = ChangeSignal()
    private var draws: Set<UUID> = []
    public init() {}
    public var isDrawn: Bool { !draws.isEmpty }
    /// 返回收起幕布的闭包，重复调用无害；成功、失败、取消三条路径都要调用。
    public func draw() -> @MainActor () -> Void {
        let id = UUID(); draws.insert(id); changes.send()
        return { [weak self] in if self?.draws.remove(id) != nil { self?.changes.send() } }
    }
}

extension Capability where Service == any ActionHandoff { public static var handoff: Self { Self("host.handoff") } }
extension Capability where Service == any Clipboard { public static var clipboard: Self { Self("host.clipboard") } }
extension Capability where Service == any ImageFiles { public static var imageFiles: Self { Self("host.imageFiles") } }
extension Capability where Service == any Preferences { public static var preferences: Self { Self("host.preferences") } }
extension Capability where Service == any SystemEvents { public static var systemEvents: Self { Self("host.systemEvents") } }
extension Capability where Service == any SelectedTextSource { public static var selectedText: Self { Self("host.selectedText") } }
extension Capability where Service == any ClipboardBorrow { public static var clipboardBorrow: Self { Self("host.clipboardBorrow") } }
extension Capability where Service == Curtain { public static var curtain: Self { Self("host.curtain") } }
