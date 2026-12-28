import AppWords
import SwiftUI

/// 一组里能排先后的行（菜单栏常用项、搜索模式）：拖左侧的把手，或 ⌥↑ ⌥↓。松手才存，拖的时候只在页面里排。
/// 行高固定，行与行之间一条线；页面自己画线，拖起来的那一行要整个盖住别的行和线。
let reorderRowHeight: CGFloat = 40

/// 正拖着的那一行。
struct RowDrag<ID: Hashable> {
    let id: ID, from: Int
    var to: Int, offset: CGFloat
    /// 连同行间的线。
    private static var step: CGFloat { reorderRowHeight + 1 }

    /// 拖过半行就换位。
    static func place(_ from: Int, moved height: CGFloat, of count: Int) -> Int { min(max(from + Int((height / step).rounded()), 0), count - 1) }
    /// 显示的次序，连同正拖着的。
    static func arranged<Item>(_ items: [Item], by id: KeyPath<Item, ID>, while drag: Self?) -> [Item] {
        var items = items
        if let drag, items.indices.contains(drag.to), let index = items.firstIndex(where: { $0[keyPath: id] == drag.id }) { items.insert(items.remove(at: index), at: drag.to) }
        return items
    }
    /// 挪一格并念出第几项；到头了什么也不做。
    static func nudge(_ id: ID, by offset: Int, in ids: [ID], move: (ID, Int) -> Void) {
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + offset) else { return }
        move(id, index + offset)
        AccessibilityNotification.Announcement(tr("第 \(String(index + offset + 1)) 项")).post()
    }
    /// 拖起来的那一行离它现在排到的位置多远。
    fileprivate var lift: CGFloat { offset - CGFloat(to - from) * Self.step }
}

/// 左侧的把手。
struct DragHandle<ID: Hashable>: View {
    let id: ID, ids: [ID]
    @Binding var drag: RowDrag<ID>?
    let move: (ID, Int) -> Void

    var body: some View {
        Image(systemName: "equal").font(.system(size: 13)).foregroundStyle(.quiet).frame(width: 16, height: reorderRowHeight).contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { value in
                    guard let from = ids.firstIndex(of: id) else { return }
                    let height = value.translation.height
                    drag = RowDrag(id: id, from: from, to: RowDrag<ID>.place(from, moved: height, of: ids.count), offset: height)
                }
                .onEnded { _ in
                    guard let to = drag?.to else { return }
                    drag = nil
                    move(id, to)
                })
            .accessibilityLabel(tr("拖动排序"))
    }
}

extension View {
    /// 能排序的一行：拖着时浮起来，旁白有「上移」「下移」。
    func reorderable<ID: Hashable>(_ id: ID, drag: RowDrag<ID>?, title: String, nudge: @escaping (Int) -> Void) -> some View {
        let isDragged = drag?.id == id
        return background { if isDragged { RoundedRectangle(cornerRadius: 9).fill(.page).shadow(color: .black.opacity(0.25), radius: 9, y: 6).padding(.horizontal, -4) } }
            .overlay { if isDragged { RoundedRectangle(cornerRadius: 9).strokeBorder(Color(nsColor: .separatorColor)).padding(.horizontal, -4).allowsHitTesting(false) } }
            .offset(y: isDragged ? drag!.lift : 0)
            .zIndex(isDragged ? 1 : 0)
            .accessibilityElement(children: .contain).accessibilityLabel(title)
            .accessibilityAction(named: tr("上移")) { nudge(-1) }
            .accessibilityAction(named: tr("下移")) { nudge(1) }
    }
}
