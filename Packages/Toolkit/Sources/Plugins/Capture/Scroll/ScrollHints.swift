import AppKit
import Contracts
import Look
import Words

/// 拼接途中要告诉用户的话。没有就是一切顺利。
enum ScrollHint: Equatable {
    case begin, backward, rightward, leftward, busy, lost, repeated, moving, limit, reframed, finishing
    /// 分块没存成，附原因。
    case stuck(String)
    /// 拼接停在这里，等用户做点什么。
    var isPaused: Bool { switch self { case .begin, .rightward, .busy, .finishing: false; default: true } }
}
/// 预览面板与提示条上的按钮。
enum ScrollCommand { case finish, undo, cancel, retry, shrink, reconfirm }

/// 选区旁的那句话。测试给不显示的替身。
@MainActor protocol HintPresenting: AnyObject {
    func show(_ hint: ScrollHint?, canUndo: Bool)
    func close()
}

extension ScrollHint {
    static let width: CGFloat = 318
    /// 这两句按钮多，别的语言缩短了仍放不下 318 时照内容加宽；中文放得下。
    @MainActor func width(of content: StatusStrip.Content) -> CGFloat {
        guard self == .reframed || self == .repeated else { return Self.width }
        return max(Self.width, StatusStrip(content).intrinsicContentSize.width)
    }
    /// 提示条上的内容；`.lost` 不用条，另画在选区里。
    @MainActor func strip(canUndo: Bool, run: @escaping (ScrollCommand) -> Void) -> StatusStrip.Content? {
        func button(_ title: String, _ command: ScrollCommand, isPrimary: Bool = true) -> StatusStrip.Button { .init(title, isPrimary: isPrimary) { run(command) } }
        let cancel = StatusStrip.Button(tr("取消"), symbol: "xmark") { run(.cancel) }
        return switch self {
        case .rightward: .init(.symbol("arrow.right", .labelColor), tr("向右滚动"), buttons: [cancel])
        case .leftward: .init(.symbol("pause", .labelColor), tr("向右滚才会继续"), buttons: [button(tr("完成"), .finish, isPrimary: false), cancel])
        case .begin: .init(.symbol("arrow.down", .labelColor), tr("向下滚动"), buttons: [cancel])
        case .backward: .init(.symbol("pause", .labelColor), tr("向下滚才会继续"), buttons: [button(tr("完成"), .finish, isPrimary: false), cancel])
        case .busy: .init(.busy, tr("正在拼接，先别滚"), buttons: [cancel])
        case .lost: nil
        case .repeated: .init(.warning, tr("内容重复"), buttons: canUndo ? [button(tr("完成"), .finish, isPrimary: false), button(tr("撤回末段"), .undo), cancel] : [button(tr("完成"), .finish), cancel])
        case .moving: .init(.warning, tr("画面一直在动"), buttons: [button(tr("缩小选区"), .shrink), cancel])
        case .limit: .init(.warning, tr("到长度上限了"), buttons: [button(tr("完成"), .finish), cancel])
        case .stuck(let why): .init(.failure, why, buttons: [button(tr("完成"), .finish, isPrimary: false), button(tr("重试"), .retry), cancel])
        case .reframed: .init(.warning, tr("分辨率变了，已暂停"), buttons: [button(tr("完成"), .finish, isPrimary: false), button(tr("重新预览"), .reconfirm)])   // 再加 × 就写不下了，预览面板上有
        case .finishing: .init(.busy, tr("正在拼接"))
        }
    }
}

/// 正式的样子：带按钮的条贴在选区下方，不占住要滚的地方；「滚动过快」照画板画在选区里靠下，鼠标与滚轮都穿过去。
/// 都是不收键盘、不进画面的面板。
@MainActor final class HintPanels: HintPresenting {
    private let place: CGRect?, run: (ScrollCommand) -> Void
    private var strip: (view: StatusStrip, panel: FloatingPanel, width: CGFloat)?, badge: FloatingPanel?, shown: ScrollHint?
    /// - Parameter place: 选区，AppKit 全局坐标。
    init(at place: CGRect?, run: @escaping (ScrollCommand) -> Void) { self.place = place; self.run = run }

    func show(_ hint: ScrollHint?, canUndo: Bool) {
        defer { if hint != shown { shown = hint; strip?.view.speak() } }
        if hint == .lost { showBadge() } else { badge?.close(); badge = nil }
        guard let content = hint?.strip(canUndo: canUndo, run: run) else { strip?.panel.close(); strip = nil; return }
        let width = hint!.width(of: content)
        if let strip, strip.width == width { strip.view.content = content; return }
        strip?.panel.close()   // 宽度定了就改不了，换一条
        let view = StatusStrip(content, width: width), panel = FloatingPanel(content: view)
        strip = (view, panel, width)
        if let place { panel.place(below: place) } else { panel.placeAsPanel() }
        panel.show()
    }
    private func showBadge() {
        guard badge == nil else { return }
        let view = LostBadge(), panel = FloatingPanel(content: view)
        panel.ignoresMouseEvents = true
        if let place { panel.place { CGRect(x: (place.midX - $0.width / 2).rounded(), y: place.minY + 54 - $0.height, width: $0.width, height: $0.height) } } else { panel.placeAsPanel() }
        badge = panel
        panel.show()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: LostBadge.text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
    func close() { strip?.panel.close(); badge?.close(); strip = nil; badge = nil }
}

/// 「滚动过快，往回滚一点」。
final class LostBadge: FloatingPlate {
    static var text: String { tr("滚动过快，往回滚一点") }
    init() {
        super.init(radius: 7, elevation: .label)
        let icon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .regular)) ?? NSImage())
        icon.contentTintColor = .warning
        icon.setAccessibilityElement(false)
        icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
        let row = NSStackView(views: [icon, NSTextField(labelWithString: Self.text)])
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 10)   // 文字框右边自带 2 点空
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor), row.topAnchor.constraint(equalTo: topAnchor),
                                     row.bottomAnchor.constraint(equalTo: bottomAnchor), heightAnchor.constraint(equalToConstant: 34)])
    }
}

extension ScreenTarget {
    /// 选区在 AppKit 全局坐标里的位置。只用来摆提示条，找不到就当没有。
    @MainActor var place: CGRect? {
        guard case .region(let rect, let display) = self,
              let frame = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == display.id })?.frame else { return nil }
        return CGRect(x: frame.minX + rect.minX / display.scale, y: frame.maxY - rect.maxY / display.scale, width: rect.width / display.scale, height: rect.height / display.scale)
    }
}
