import AppKit

/// 取词借用的那块剪贴板：存下、读出、还原。都在自己的串行队列上：别的应用给数据慢时不能卡住主线程。
class BorrowedClipboard: @unchecked Sendable {
    typealias Entry = [(type: String, data: Data)]
    struct Saved: Sendable {
        var count: Int
        /// 逐个条目，类型保持原来的次序。
        var items: [Entry]
    }
    struct Copied: Sendable { var count: Int, text: String?, hasFiles: Bool }

    /// 现有内容超过这么多就不借。
    static let limit = 32 * 1024 * 1024
    private static let promises = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    private static let files: Set<NSPasteboard.PasteboardType> = Set([.fileURL, .init("NSFilenamesPboardType")] + promises)

    /// 内容只在 `queue` 上碰；计数只是取一个数，哪里都能读。
    private let pasteboard: NSPasteboard, isReadable: (@Sendable () -> Bool)?
    private let queue = DispatchQueue(label: "local.popdo.selected-text", qos: .userInitiated)

    /// - Parameter isReadable: 现在能不能不经询问就读。不写时看系统的设置。
    init(_ pasteboard: NSPasteboard, isReadable: (@Sendable () -> Bool)? = nil) { self.pasteboard = pasteboard; self.isReadable = isReadable }

    var changeCount: Int { pasteboard.changeCount }
    /// 设成「询问」时一读就弹窗；设成「拒绝」时读到的是空的，照着还原等于清掉用户的内容。
    private var mayRead: Bool {
        if let isReadable { return isReadable() }
        guard #available(macOS 15.4, *) else { return true }
        return pasteboard.accessBehavior != .ask && pasteboard.accessBehavior != .alwaysDeny
    }

    /// 存下全部条目与类型。不让读、有一样存不下、太大，或读着时变了，都返回 nil。
    func save() async -> Saved? {
        await withCheckedContinuation { done in queue.async { done.resume(returning: self.saveNow()) } }
    }
    private func saveNow() -> Saved? {
        let count = pasteboard.changeCount
        guard mayRead, let items = pasteboard.pasteboardItems, !items.isEmpty || (pasteboard.types ?? []).isEmpty else { return nil }
        var room = Self.limit, saved: [Entry] = []
        for item in items {
            // 许诺的文件由原来的应用现给，换成自己写回去就再也拿不到。
            guard item.availableType(from: Self.promises) == nil else { return nil }
            var entry: Entry = []
            for type in item.types {
                guard let data = item.data(forType: type), data.count <= room else { return nil }
                room -= data.count
                entry.append((type.rawValue, data))
            }
            saved.append(entry)
        }
        guard Self.items(saved) != nil, pasteboard.changeCount == count else { return nil }
        return Saved(count: count, items: saved)
    }
    /// 有一样写不回去就是 nil。
    private static func items(_ saved: [Entry]) -> [NSPasteboardItem]? {
        var items: [NSPasteboardItem] = []
        for entry in saved {
            let item = NSPasteboardItem()
            for (type, data) in entry { guard item.setData(data, forType: .init(type)) else { return nil } }
            items.append(item)
        }
        return items
    }

    /// 对方复制出来的。带文件时不读文字：文件名不是用户想要的话。
    func copied() async -> Copied {
        await withCheckedContinuation { done in
            queue.async {
                let count = self.pasteboard.changeCount
                let types = Set((self.pasteboard.types ?? []) + (self.pasteboard.pasteboardItems ?? []).flatMap(\.types))
                let hasFiles = !types.isDisjoint(with: Self.files)
                done.resume(returning: Copied(count: count, text: hasFiles ? nil : self.pasteboard.string(forType: .string), hasFiles: hasFiles))
            }
        }
    }
    /// 计数还是 `count` 才写回，返回写回后的计数；已经是别人的新内容时不动它，返回 nil。
    func restore(_ saved: Saved, ifStill count: Int) async -> Int? {
        await withCheckedContinuation { done in
            queue.async {
                let items = Self.items(saved.items) ?? []       // 存的时候试过，写得回去
                guard self.pasteboard.changeCount == count else { return done.resume(returning: nil) }
                // 清空给出的计数就是写完后的，写条目不再加。
                let restored = self.pasteboard.clearContents()
                if !items.isEmpty { self.pasteboard.writeObjects(items) }
                done.resume(returning: restored)
            }
        }
    }
}
