import AppKit
import AppWords
import Contracts
import Hotkeys
import Look
import SwiftUI

/// 一页里键帽共用的录入状态。不认识 `HotkeyCenter`，也不改任何绑定：录到的组合只交给调用方，怎么处理由调用方定。
@MainActor @Observable final class KeyRecorder {
    /// 没被收下的组合，红框显示。留到重新录入、录别的动作、按 Esc 或离开这一页。
    struct Failure: Equatable { let id: ActionID, combo: KeyCombo, reason: String }

    /// 正在录入的动作。
    private(set) var recording: ActionID?
    /// 已按下、还没松手的组合。
    private(set) var pending: KeyCombo?
    private(set) var failure: Failure?
    /// 刚录成的组合是各个应用里通行的，如 ⌘N：提醒一句，不拦。与 `failure` 留到同样的时候。
    private(set) var reminded: ActionID?
    /// 开始录入之前。收按键的视图在这里让窗口拿到键盘。
    @ObservationIgnored var willBegin: () -> Void = {}
    /// 开始录入时传动作，结束时传 nil。录入期间要撤下全部全局键，否则系统会先吃掉按键并触发业务。
    @ObservationIgnored var onRecording: (ActionID?) -> Void = { _ in }
    /// 录到了一个组合。收下返回 nil，不收返回短原因；结果由调用方播报。
    @ObservationIgnored var record: (ActionID, KeyCombo) -> String? = { _, _ in nil }
    /// 录入时按了删除键。
    @ObservationIgnored var clear: (ActionID) -> Void = { _ in }

    func begin(_ id: ActionID, _ title: String) {
        cancel()
        willBegin()
        recording = id
        onRecording(id)
        Self.announce(tr("正在录入「\(title)」的快捷键。按下新的组合键，Esc 取消，删除键清除。"))
    }
    /// 结束录入，已经显示的失败原因留着。
    func end() {
        guard recording != nil else { return }
        recording = nil; pending = nil
        onRecording(nil)
    }
    /// 结束录入并恢复显示原来的键。
    func cancel() { end(); if failure != nil { failure = nil }; if reminded != nil { reminded = nil } }
    /// 不是录入来的组合也没被收下，如恢复默认时。
    func fail(_ id: ActionID, _ combo: KeyCombo, _ reason: String) { cancel(); failure = Failure(id: id, combo: combo, reason: reason) }

    /// 按下。真正交出要等松手：此刻就注册的话，手还没离开，这一下可能又被当成新热键执行一次。
    func press(_ combo: KeyCombo) {
        guard let id = recording else { return }
        switch combo {
        case KeyCombo(53): cancel()                                                // Esc
        case KeyCombo(51), KeyCombo(117): cancel(); clear(id)                      // 两种删除键
        default: failure = nil; pending = combo
        }
    }
    /// 主键松开，或修饰键松开了一部分。按着 ⌘ 时系统不送主键的松开，所以两种都认。
    func release() {
        guard let id = recording, let combo = pending else { return }
        pending = nil
        guard let reason = record(id, combo) else {
            if combo.commonUse != nil { reminded = id }
            return end()
        }
        failure = Failure(id: id, combo: combo, reason: reason)
        onRecording(id)   // 录入继续，可以直接再按一个；调用方试着注册时可能已经放回了全局键
    }
    static func announce(_ text: String) { AccessibilityNotification.Announcement(text).post() }
}

/// 键帽菜单里的一项。
struct KeyCommand: Identifiable {
    let title: String, symbol: String
    var isEnabled = true
    /// 可勾选的项现在有没有勾；nil 即普通的一项。
    var isOn: Bool?
    let run: @MainActor () -> Void
    var id: String { title }

    @MainActor static func record(_ id: ActionID, _ title: String, isBound: Bool, in recorder: KeyRecorder) -> Self {
        Self(title: isBound ? tr("重新录入") : tr("录入"), symbol: "pencil") { recorder.begin(id, title) }
    }
}
/// 同一份菜单，键帽和行的右键菜单都用它。每个子数组一段。
struct KeyCommandList: View {
    let sections: [[KeyCommand]]
    var body: some View {
        ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
            if index > 0 { Divider() }
            ForEach(section) { command in
                if let isOn = command.isOn {
                    Toggle(command.title, isOn: Binding(get: { isOn }, set: { _ in command.run() })).disabled(!command.isEnabled)
                } else {
                    Button(action: command.run) { Label(command.title, systemImage: command.symbol) }.disabled(!command.isEnabled)
                }
            }
        }
        .labelStyle(.titleAndIcon)
    }
}

/// 可单独使用的键帽：显示、点了弹菜单、「+」、行内录入、没录成时的红框与原因。
/// 用它的那一页要放一次 `.background { KeyCapture(recorder: …) }`，否则收不到按键。
struct KeyField: View {
    let title: String, id: ActionID, binding: HotkeyBinding?
    let recorder: KeyRecorder
    /// 点已有键帽弹出的菜单。
    let menu: [[KeyCommand]]
    /// 功能关着：键帽变淡，没绑定时不显示「+」。
    var isPaused = false

    var body: some View {
        if let failure = recorder.failure, failure.id == id {
            KeyMessage(failure.reason, isFailure: true)
            Button { recorder.begin(id, title) } label: { KeyFrame(.failure) { Text(failure.combo.displayText).tracking(1) } }
                .help(tr("重新录入"))
                .accessibilityLabel(label)
                .accessibilityValue(binding.map { tr("没有改成 \(failure.combo.spokenText)，\(failure.reason)，仍是 \($0.combo.spokenText)") }
                    ?? tr("没有改成 \(failure.combo.spokenText)，\(failure.reason)，仍未设置"))
                .buttonStyle(.plain)
        } else if recorder.recording == id {
            Button { recorder.cancel() } label: {
                KeyFrame(.tint) {
                    if let pending = recorder.pending { Text(pending.displayText).tracking(1) } else {
                        Text(tr("按下组合键"))
                        Text(tr("Esc 取消")).foregroundStyle(.quiet)
                    }
                }
            }
            .help(tr("松开后生效，⌫ 清除。按了没有反应，说明组合键已被占用，换一个。"))
            .accessibilityLabel(label).accessibilityValue(tr("正在录入"))
            .buttonStyle(.plain)
        } else if let binding {
            if recorder.reminded == id, let use = binding.combo.commonUse {
                Text(tr("\(binding.combo.displayText) 常用来\(use)")).font(.system(size: 12)).foregroundStyle(.quiet).lineLimit(1).fixedSize()
                    .help(tr("设成「\(title)」后，其他应用收不到它。"))
            }
            KeyMenu(text: binding.hold ? tr("按住 \(binding.combo.displayText)") : binding.combo.displayText, menu: menu)
                .opacity(isPaused ? 0.55 : 1)
                .accessibilityLabel(label).accessibilityValue(binding.hold ? tr("\(binding.combo.spokenText)，按住") : binding.combo.spokenText)
        } else if !isPaused {
            Button { recorder.begin(id, title) } label: { EmptyKeyCap() }
                .help(tr("录入快捷键"))
                .accessibilityLabel(label).accessibilityValue(tr("未设置"))
                .buttonStyle(.plain)
        }
    }
    private var label: String { tr("「\(title)」的快捷键") }
}
/// 点了弹菜单的键帽。
struct KeyMenu: View {
    let text: String, menu: [[KeyCommand]]
    var body: some View {
        Menu { KeyCommandList(sections: menu) } label: { KeyCap(text) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}
/// 录入框与没录成的红框。
private struct KeyFrame<Style: ShapeStyle, Content: View>: View {
    let style: Style, content: Content
    init(_ style: Style, @ViewBuilder content: () -> Content) { self.style = style; self.content = content() }
    var body: some View {
        HStack(spacing: 10) { content }.font(.system(size: 12)).lineLimit(1).fixedSize()
            .padding(.horizontal, 10).frame(height: 26)
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(style, lineWidth: 2) }
            .contentShape(.rect(cornerRadius: 7))
    }
}
/// 键帽左边的短语：红的是这次没录成，橙的是保存过的键没有生效。
struct KeyMessage: View {
    let text: String, isFailure: Bool
    init(_ text: String, isFailure: Bool = false) { self.text = text; self.isFailure = isFailure }
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 12)).accessibilityHidden(true)
            Text(text).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
        }.foregroundStyle(isFailure ? .failure : .warning)
    }
}

/// 录入期间截住本应用收到的按键。用应用内的事件监听而不是视图的 keyDown：它排在主菜单、界面快捷键和输入法之前，
/// 一次按键因此只有录入这一个去处；按着 ⌘ 松开主键的事件也只有这里收得到。只看得到发给本应用的按键，不需要授权。
struct KeyCapture: NSViewRepresentable {
    let recorder: KeyRecorder
    func makeNSView(context: Context) -> KeyCaptureView { KeyCaptureView(recorder: recorder) }
    func updateNSView(_ view: KeyCaptureView, context: Context) {}
}

/// 本身不可见，只借它的生命周期：离开窗口（换页、关窗）即撤掉监听并取消录入。
@MainActor final class KeyCaptureView: NSView {
    private let recorder: KeyRecorder, comeForward: () -> Void
    private var monitor: Any?
    private var resignation: (any NSObjectProtocol)?
    /// - Parameter comeForward: 只为测试替换，免得抢前台。
    init(recorder: KeyRecorder, comeForward: @escaping () -> Void = { NSApp.comeForward() }) {
        self.recorder = recorder; self.comeForward = comeForward
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError("不从 nib 创建") } // 不译：内部

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard let window else { return }
        // 离开窗口时不撤：换页时新页的视图可能已经接上了同一个录入状态，撤掉的会是它的。
        recorder.willBegin = { [weak self] in self?.takeKeyboard() }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.consumes(event) == true } ? nil : event
        }
        // 切到别的应用或窗口后收不到按键了，不能让全部全局键一直停着。
        resignation = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.recorder.end() }
        }
    }
    private func stop() {
        monitor.map(NSEvent.removeMonitor); monitor = nil
        resignation.map(NotificationCenter.default.removeObserver); resignation = nil
        recorder.cancel()
    }
    /// 在后面的窗口上点右键也能选「录入」，窗口并不会因此拿到键盘：按键收不到，也等不到「失去键盘」来结束，全局键会一直停着。
    private func takeKeyboard() {
        guard let window, !window.isKeyWindow else { return }
        comeForward()
        window.makeKeyAndOrderFront(nil)
    }
    /// 点的是能打字的地方。
    private func hitsText(_ event: NSEvent) -> Bool {
        guard let content = window?.contentView, let hit = content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) else { return false }
        return sequence(first: hit, next: \.superview).contains { $0 is NSText || ($0 as? NSTextField)?.isEditable == true }
    }
    /// 返回 true 即已由录入用掉，不再往下传。
    func consumes(_ event: NSEvent) -> Bool {
        guard let window, event.windowNumber == window.windowNumber else { return false }
        guard recorder.recording != nil else {
            // 红框还在、录入已经结束：Esc 收起它。正在查找框里打字时，Esc 归查找框和输入法。
            guard recorder.failure != nil, event.type == .keyDown, event.keyCode == 53, !(window.firstResponder is NSText) else { return false }
            recorder.cancel()
            return true
        }
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            // 没录成时录入还在继续，只看得到红框；左键右键都会让查找框得到焦点。不结束的话，接着在查找框里打的字会被截走，删除键还会清掉原来的键。
            if hitsText(event) { recorder.end() }
            return false
        case .keyDown:
            if event.isARepeat { return true }
            let combo = KeyCombo(event.keyCode, KeyCombo.Modifiers(event.modifierFlags))
            // 单独的 Tab 照常移动焦点，等于放弃录入。
            if combo.keyCode == 48, combo.modifiers.subtracting(.shift).isEmpty { recorder.end(); return false }
            recorder.press(combo)
            return true
        case .keyUp:
            guard recorder.pending?.keyCode == event.keyCode else { return false }   // 比如用空格按下「+」，它的松开要还给按钮
            recorder.release()
            return true
        default:
            if let pending = recorder.pending, !KeyCombo.Modifiers(event.modifierFlags).isSuperset(of: pending.modifiers) { recorder.release() }
            return false
        }
    }
}

extension KeyCombo {
    /// 各个应用里通行的用法，设成全局键后别的应用就收不到了。只列能录进来的：⌘⏎、⌘S、⌘O 这些已是本应用界面里的固定按键，录入时就会被拦下。
    @MainActor var commonUse: String? { modifiers == .command ? Self.commonUses[keyText] : nil }
    private static let commonUses = ["N": tr("新建"), "P": tr("打印"), "T": tr("新建标签页"), "R": tr("刷新")]
}
extension KeyCombo.Modifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        let pairs: [(NSEvent.ModifierFlags, Self)] = [(.command, .command), (.option, .option), (.control, .control), (.shift, .shift)]
        self = pairs.reduce(into: []) { if flags.contains($1.0) { $0.insert($1.1) } }
    }
}
