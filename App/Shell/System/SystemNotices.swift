import AppKit
import Contracts
import Look

/// 一条提示怎么上屏。测试换成只记录的替身。
@MainActor protocol NoticePresenting: AnyObject {
    /// 不激活、不收键盘地显示，旁白念一次。返回收起它的闭包。
    /// - Parameter onClose: 用户点了 ×，只有常驻的有。
    func present(_ notice: Notice, onButton: @escaping @MainActor () -> Void, onClose: @escaping @MainActor () -> Void) -> @MainActor () -> Void
}

/// 提示按钮引出的一次工作，做完之前占住前台，关掉它留下的窗口才回得到原来的应用。
/// 按钮里起的 `Task` 会继承 `current`，全部结束时它随之放掉，占用也就结束，不用组件告诉框架做完没有。
/// 路由给会话起的 `Task` 同样继承：一次性动作正该算在内，持续动作要由按钮用 `Task.detached` 发起，见 `Notices.show`。
private final class NoticeWork: Sendable {
    @TaskLocal static var current: NoticeWork?
    private let hold: FocusKeeper.Hold, revoked: Subscription
    /// 组件停用后不再占着，不等它收尾。
    @MainActor init(_ hold: FocusKeeper.Hold, _ owner: Owner) { self.hold = hold; revoked = owner.onRevoke { hold.end() } }
    deinit { DispatchQueue.main.async { [hold] in MainActor.assumeIsolated { hold.end() } } }   // 可能在别的线程上放掉
}

/// 能力 `.notices`。全应用一份，按 Owner 记账；没有提示时不留面板、不留定时器。
@MainActor final class SystemNotices {
    private final class Item {
        let owner: Owner, key: String?
        var hide: @MainActor () -> Void = {}, timer: Task<Void, Never>?, revoked: Subscription?
        init(owner: Owner, key: String?) { self.owner = owner; self.key = key }
    }
    private var items: [Item] = []
    private let presenter: any NoticePresenting, focus: FocusKeeper, wait: @MainActor (Duration) async throws -> Void
    var isIdle: Bool { items.isEmpty }
    /// - Parameter wait: 只为测试替换真实的计时。
    init(presenter: any NoticePresenting = NoticePanels(), focus: FocusKeeper = .shared, wait: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.presenter = presenter; self.focus = focus; self.wait = wait
    }

    func service(for owner: Owner) -> any Notices { Door(center: self, owner: owner) }
    private func show(_ notice: Notice, _ owner: Owner, _ onButton: (@MainActor () -> Void)?) {
        guard owner.isActive else { return }
        if let key = notice.key { dismiss(key, owner) }
        let item = Item(owner: owner, key: notice.key)
        items.append(item)
        item.hide = presenter.present(notice, onButton: { [weak self, weak item] in
            guard let self, let item, items.contains(where: { $0 === item }) else { return }
            // 按了就收起，常驻的除外。先收再执行：按钮里常会用同一个 key 弹下一条。
            if !notice.stays { remove(item) }
            guard let onButton else { return }
            NoticeWork.$current.withValue(NoticeWork(focus.hold(), owner)) { onButton() }
        }, onClose: { [weak self, weak item] in if let self, let item { remove(item) } })
        item.revoked = owner.onRevoke { [weak self, weak item] in if let self, let item { remove(item) } }
        guard !notice.stays else { return }
        // 提示自己的计时不算那次工作：按钮里再弹一条时，不能多占四秒。
        item.timer = NoticeWork.$current.withValue(nil) {
            Task { [weak self, weak item, wait] in
                guard (try? await wait(.seconds(4))) != nil, let self, let item else { return }
                remove(item)
            }
        }
    }
    /// 认的是哪一位 Owner，不是哪个组件：停用前的旧实例迟到地来收，不能收掉新实例的；两扇设置区都记在宿主名下，也互不相干。
    private func dismiss(_ key: String, _ owner: Owner) {
        items.filter { $0.key == key && $0.owner === owner }.forEach(remove)
    }
    private func remove(_ item: Item) {
        guard let index = items.firstIndex(where: { $0 === item }) else { return }
        items.remove(at: index)
        item.timer?.cancel(); item.revoked?.cancel()
        item.hide()
    }
    private final class Door: Notices {
        let center: SystemNotices, owner: Owner
        init(center: SystemNotices, owner: Owner) { self.center = center; self.owner = owner }
        func show(_ notice: Notice, onButton: (@MainActor () -> Void)?) { center.show(notice, owner, onButton) }
        func dismiss(key: String) { center.dismiss(key, owner) }
    }
}

/// 真的面板：每条一块，收起即放掉。
@MainActor final class NoticePanels: NoticePresenting {
    struct Screen { var frame: CGRect, visible: CGRect }

    func present(_ notice: Notice, onButton: @escaping @MainActor () -> Void, onClose: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        let panel = FloatingPanel(content: StatusStrip(Self.content(notice, onButton: onButton, onClose: onClose), kind: Self.kind(of: notice)))
        panel.title = notice.title
        let mouse = NSEvent.mouseLocation   // 只取弹出这一刻的：面板不跟着指针跑
        panel.place { size in
            Self.frame(size, at: notice.place, pointer: mouse, screens: NSScreen.screens.map { Screen(frame: $0.frame, visible: $0.visibleFrame) })
        }
        panel.show()
        return { panel.close() }
    }
    static func kind(of notice: Notice) -> StatusStrip.Kind { notice.isOneLine ? .line : .notice }
    static func content(_ notice: Notice, onButton: @escaping @MainActor () -> Void, onClose: @escaping @MainActor () -> Void) -> StatusStrip.Content {
        let lead: StatusStrip.Lead = switch notice.tone {
        case .done: .done
        case .plain: notice.showsIcon ? .symbol("info.circle", .secondaryLabelColor) : .blank
        case .warning: .warning
        }
        var buttons = notice.button.map { [StatusStrip.Button($0, isPrimary: false, run: onButton)] } ?? []
        // 常驻的不会自己走，要给用户一个收起它的办法。
        if notice.stays { buttons.append(.init("关闭", symbol: "xmark", run: onClose)) }
        var content = StatusStrip.Content(lead, notice.title, detail: notice.detail, buttons: buttons)
        content.isDetailCode = notice.isDetailCode; content.spoken = notice.spoken
        return content
    }

    /// 贴在目标外侧下缘、左边对齐；放不下就落在目标里面的下缘、左右居中（画板 LangQuick、WinLimit）。
    /// - Parameters:
    ///   - place: `near` 的矩形是 CG 全局坐标：主屏左上角为原点，向下增。
    ///   - pointer: AppKit 全局坐标：主屏左下角为原点，向上增。返回值与 `screens` 也是。
    ///   - screens: 第一块是主屏。
    static func frame(_ size: CGSize, at place: Notice.Place, pointer: CGPoint, screens: [Screen]) -> CGRect {
        guard let main = screens.first else { return CGRect(origin: pointer, size: size) }
        let target: CGRect, screen: Screen
        switch place {
        case .pointer:
            target = CGRect(origin: pointer, size: .zero)
            screen = screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? main   // 顶在上沿时纵坐标正好等于 maxY，`contains` 不认
        case .near(let rect):
            target = CGRect(x: rect.minX, y: main.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
            func shared(_ screen: Screen) -> CGFloat { let common = screen.frame.intersection(target); return common.isNull ? 0 : common.width * common.height }
            screen = screens.reduce(main) { shared($1) > shared($0) ? $1 : $0 }   // 都不沾边时用主屏
        }
        let gap: CGFloat = if case .pointer = place { 22 } else { 14 }   // 指针箭头自己占去一截
        var frame = FloatingPanel.below(target, size: size, gap: gap, in: screen.visible)
        if frame.maxY > target.minY {
            let room = screen.visible.insetBy(dx: 10, dy: 0)
            frame.origin.x = max(room.minX, min(target.midX - size.width / 2, room.maxX - size.width)).rounded()
        }
        return frame
    }
}
