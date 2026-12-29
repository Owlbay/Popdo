import AppKit
import Contracts
import Selection
import Words

/// 区域、窗口、全屏截图。选区与采集归选区服务，这里决定选完之后做什么。
public final class ShotComponent: Component {
    public nonisolated static let manifest = ComponentManifest(
        id: "capture.shot", title: name("截图"), summary: tr("截取区域、窗口或整块屏幕，复制、保存 PNG 或交给其他工具"), enabledByDefault: true,
        actions: [
            shot("capture.shot.region", name("区域截图"), synonyms("截图、截屏"), order: 10, key: KeyCombo(1, [.control, .command])),   // ⌃⌘S
            shot("capture.shot.window", name("窗口截图"), synonyms("截取窗口"), symbol: "macwindow", order: 11),
            shot("capture.shot.display", name("全屏截图"), synonyms("截取整屏"), symbol: "display", order: 12),
            shot("capture.shot.region.after3", name("3 秒后区域截图"), synonyms("延时截图、倒计时截图"), symbol: "timer", order: 13),
            shot("capture.shot.region.after5", name("5 秒后区域截图"), synonyms("延时截图、倒计时截图"), symbol: "timer", order: 14),
            .fixedKey("capture.shot.copyAndFinish", tr("复制"), in: .selection, KeyCombo(36)),
            .fixedKey("capture.shot.key.save", tr("保存"), in: .selection, KeyCombo(1, .command)),
            .fixedKey("capture.shot.key.center", tr("从中央开始"), in: .selection, KeyCombo(49)),
            .fixedKey("capture.shot.key.switchScreen", tr("换屏"), in: .selection, KeyCombo(48)),
            .fixedKey("capture.shot.key.move.up", tr("移动 1 像素"), in: .selection, KeyCombo(126), group: "move"),
            .fixedKey("capture.shot.key.move.down", tr("移动 1 像素"), in: .selection, KeyCombo(125), group: "move"),
            .fixedKey("capture.shot.key.move.left", tr("移动 1 像素"), in: .selection, KeyCombo(123), group: "move"),
            .fixedKey("capture.shot.key.move.right", tr("移动 1 像素"), in: .selection, KeyCombo(124), group: "move"),
            .fixedKey("capture.shot.cancel", tr("取消"), in: .selection, KeyCombo(53)),
        ],
        optional: [Capability.preferences.id, Capability.handoff.id, Capability.imageFiles.id],
        permissions: [.screenCapture: tr("截图时才读取屏幕")], symbol: "dot.viewfinder")

    private nonisolated static func shot(_ id: ActionID, _ title: Name, _ aliases: Synonyms, symbol: String = "dot.viewfinder",
                                         order: Int, key: KeyCombo? = nil) -> ActionDescriptor {
        ActionDescriptor(id: id, title: title, aliases: aliases, symbol: symbol, produces: [.image],
                         requires: [Capability.selection.id, Capability.clipboard.id], permissions: [.screenCapture], onRepeat: .reveal,
                         effects: [.capturesScreen, .writesClipboard, .writesFile], placement: .init(.more, order), suggestedKey: key)
    }
    private static func options(for action: ActionID) -> SelectionOptions? {
        switch action {
        case "capture.shot.region": SelectionOptions(mode: .region)
        case "capture.shot.window": SelectionOptions(mode: .window)
        case "capture.shot.display": SelectionOptions(mode: .display)
        case "capture.shot.region.after3": SelectionOptions(mode: .region, delay: .three)
        case "capture.shot.region.after5": SelectionOptions(mode: .region, delay: .five)
        default: nil
        }
    }

    private let tools: Shot.Services
    private var running: (id: InvocationID, shot: Shot)?
    /// 选区层不在、写不出文字时的提醒：提示音加旁白。这时屏幕上是倒计时小窗、保存面板或对方的窗口。
    var remind: (String) -> Void = { NSSound.beep(); ShotToolbar.speak($0) }

    public init(context: ComponentContext) throws(ActionError) {
        tools = Shot.Services(owner: context.owner, selection: try context.service(.selection), clipboard: try context.service(.clipboard),
                              files: try? context.service(.imageFiles), handoff: try? context.service(.handoff), preferences: try? context.service(.preferences))
    }

    public func perform(_ call: Invocation) async throws(ActionError) -> Content {
        guard let options = Self.options(for: call.action) else { throw .notAccepted }
        // 换一种模式再触发也回到已有的那次。不报占用：宿主的失败提示窗会被压在选区层下面。
        if let running {
            let note = tr("先完成这次截图")
            if !running.shot.reveal(note: note) { remind(note) }
            throw .cancelled
        }
        let shot = Shot(tools)
        running = (call.id, shot)
        defer { running = nil }
        do { return try await shot.run(options) } catch {
            // 关闭功能是用户刚做的决定，不能再弹一次「未开启」。
            throw tools.owner.isActive ? error : .cancelled
        }
    }
    public func control(_ control: SessionControl, session: InvocationID) {
        if control == .reveal, let running, running.id == session { running.shot.reveal() }
    }
    public func shutdown() async throws(ActionError) { running?.shot.close() }
}
