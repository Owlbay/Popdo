import AppKit

/// 倒计时小窗。放在屏幕下方，把上方留给用户展开菜单。
/// 一开始就能收键盘，按 Esc 即可取消；用户去点别的应用后仍可点按钮取消。
final class CountdownPanel: NSPanel {
    private let number = NSTextField(labelWithString: "")
    private let onCancel: () -> Void

    init(on screen: CGRect, onCancel: @escaping () -> Void) {
        self.onCancel = onCancel
        super.init(contentRect: CGRect(x: 0, y: 0, width: 260, height: 64), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "截图倒计时"
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        animationBehavior = .none

        number.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelOperation(_:)))
        cancel.toolTip = "Esc"
        cancel.setAccessibilityLabel("取消截图")
        let row = NSStackView(views: [number, cancel])
        row.spacing = 16
        row.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        let plate = Plate(radius: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        plate.addSubview(row)
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: plate.leadingAnchor), row.trailingAnchor.constraint(equalTo: plate.trailingAnchor),
                                     row.topAnchor.constraint(equalTo: plate.topAnchor), row.bottomAnchor.constraint(equalTo: plate.bottomAnchor)])
        contentView = plate
        number.stringValue = Self.text(5)
        setContentSize(plate.fittingSize)
        setFrameOrigin(CGPoint(x: (screen.midX - frame.width / 2).rounded(), y: (screen.minY + screen.height * 0.12).rounded()))
    }
    override var canBecomeKey: Bool { true }
    static func text(_ seconds: Int) -> String { "\(seconds) 秒后截图" }

    func show(_ seconds: Int) {
        number.stringValue = Self.text(seconds)
        if !isVisible { makeKeyAndOrderFront(nil) }
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: number.stringValue, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { onCancel() } else { super.keyDown(with: event) } }
    override func cancelOperation(_ sender: Any?) { onCancel() }
}
