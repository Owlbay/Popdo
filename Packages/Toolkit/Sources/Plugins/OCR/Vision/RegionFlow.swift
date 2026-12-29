import AppKit
import Contracts
import Selection

/// 截图 OCR：框选，松手就认，结果卡留在选区下方。重新框选就认新的那一块，直到复制、转去校对或取消。
@MainActor final class RegionFlow {
    private let selection: any SelectionService, make: (ImageRef, ContentVersion, InlineFlow.Door) -> InlineFlow
    private var session: (any SelectionSession)?
    private(set) var flow: InlineFlow?
    /// 最近一下是鼠标。
    var isClick = false

    init(_ selection: any SelectionService, _ make: @escaping (ImageRef, ContentVersion, InlineFlow.Door) -> InlineFlow) { self.selection = selection; self.make = make }

    /// 又触发了一次：把选区带回最前。让开着就不动，那是用户正看着确认框。
    func reveal() { session?.stepAside()() }

    /// 返回即做完；取消抛 `.cancelled`。两种情形屏幕上都不留选区。
    func run() async throws(ActionError) {
        let session = try await selection.begin(SelectionOptions(mode: .region, confirmsOnRelease: true))
        self.session = session
        // 在框里点一下，选区服务也当成确认。那不是「复制文字」，只有回车才算。
        let watch = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp, .keyDown]) { [weak self] in self?.isClick = $0.type == .leftMouseUp; return $0 }
        var isDone = false
        defer {
            watch.map(NSEvent.removeMonitor)
            session.close(); self.session = nil
            flow?.close(); flow = nil
        }
        let door = InlineFlow.Door(aside: { session.stepAside() }, dismiss: { session.close() }, leave: { isDone = true; session.close() },
                                   again: { [weak self] in self?.flow?.card.clear() }, confirm: { session.confirm() })
        while true {
            do throws(ActionError) { _ = try await session.confirmed() } catch { if isDone { return }; throw error }
            if let flow, !flow.isEnded, flow.model.version?.isCurrent == true {
                if !isClick { flow.press() }
                continue
            }
            if let flow, !flow.isEnded { flow.card.isWaiting = true }
            let version = session.version   // 先于取图：取图途中挪了框，这张就是过期的
            do throws(ActionError) {
                let image = try await session.image()
                if Task.isCancelled { image.release(); throw .cancelled }
                flow?.close()
                let next = make(image, version, door)
                flow = next
                session.attach(next.card)
                next.speak()
            } catch {
                // 选中的东西刚刚没了，选区回到选择；要是断屏、锁屏，下一次等待会抛出来。
                guard error == .stale else { throw error }
                flow?.card.isWaiting = false
            }
        }
    }
}
