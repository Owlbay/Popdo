import AppKit
import Contracts

/// 按住一张图到松手。按下就去备文件，拖过 4 点且文件就绪才起拖；没起拖就松手，等着的那一下作废。
/// 起拖后它就是拖动的来源，自己留着自己到拖动结束：图可能中途被移出架子。
@MainActor final class ShelfDrag: NSObject, @MainActor NSDraggingSource {
    let event: NSEvent
    var file: URL?
    /// 正在备的那个文件，放掉即取消。
    var preparation: Subscription?
    private var onEnd: (() -> Void)?, itself: ShelfDrag?

    init(_ event: NSEvent) { self.event = event }
    func isPulled(to now: NSEvent) -> Bool { hypot(now.locationInWindow.x - event.locationInWindow.x, now.locationInWindow.y - event.locationInWindow.y) > 4 }

    /// 拖的是真实文件的地址：「选择文件」对话框、网页的上传框、聊天窗口和访达都认。
    /// - Parameter frame: 拖动图样在 `view` 里的位置。
    func lift(_ file: URL, picture: NSImage, frame: CGRect, from view: NSView, by hands: ShelfHands, onEnd: @escaping () -> Void) {
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        item.setDraggingFrame(frame, contents: picture)
        self.onEnd = onEnd; itself = self
        hands.lift(item, event, view, self)
    }
    /// 只许复制，目标不能把文件移走。
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { end() }
    func end() { onEnd?(); onEnd = nil; itself = nil }
}
