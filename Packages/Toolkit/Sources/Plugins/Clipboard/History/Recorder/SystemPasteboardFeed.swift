import AppKit

/// 唯一碰通用剪贴板的文件。读写都在自己的串行队列上：别的应用给数据慢时不能卡住主线程。
final class SystemPasteboardFeed: PasteboardFeed, @unchecked Sendable {
    /// 类型与内容只在 `queue` 上碰；计数与访问设置在主线程读，都只是取一个数。
    private let pasteboard: NSPasteboard
    private let queue = DispatchQueue(label: "local.mactoolkit.clipboard-history", qos: .utility)

    /// - Parameter pasteboard: 测试给自己命名的私有剪贴板。
    init(_ pasteboard: NSPasteboard) { self.pasteboard = pasteboard }

    var changeCount: Int { pasteboard.changeCount }
    var access: PasteboardAccess {
        guard #available(macOS 15.4, *) else { return .allowed }
        // `.default` 当作系统没有在拦：用户点「开始记录」时已经当着他的面读过一次，被拒会变成别的值。
        return switch pasteboard.accessBehavior {
        case .ask: .asks
        case .alwaysDeny: .denied
        default: .allowed
        }
    }
    func snapshot(expecting count: Int, admit: @escaping @Sendable (PasteboardHeader) -> Bool) async -> PasteboardRead {
        await withCheckedContinuation { done in queue.async { done.resume(returning: self.read(count, admit)) } }
    }
    private func read(_ count: Int, _ admit: (PasteboardHeader) -> Bool) -> PasteboardRead {
        guard pasteboard.changeCount == count else { return .changed }
        let items = pasteboard.pasteboardItems ?? [], header = header(items), types = header.types
        guard admit(header) else { return .rejected }

        var snapshot = PasteboardSnapshot()
        snapshot.files = items.compactMap { item in
            guard let text = item.string(forType: .fileURL), let url = URL(string: text), url.isFileURL else { return nil }
            return (url as NSURL).filePathURL ?? url   // 有的应用给的是按编号的引用
        }
        if snapshot.files.isEmpty {
            snapshot.text = pasteboard.string(forType: .string)
            // 只读会用到的那几种。
            if Snapshot.prefersImage(over: snapshot.text), let type = Snapshot.images.first(where: types.contains), let data = pasteboard.data(forType: .init(type)) {
                snapshot.image = PasteboardImage(type: type, data: data)
            } else {
                for type in Snapshot.rich where types.contains(type) { snapshot.rich[type] = pasteboard.data(forType: .init(type)) }
            }
        }
        // 清空才让计数加一，随后写上的不加：读着时可能才写上内容或机密标记，所以照现在的类型重新判定，不凭计数没变就放行。
        let now = self.header(pasteboard.pasteboardItems ?? [])
        guard pasteboard.changeCount == count else { return .changed }
        guard admit(now) else { return .rejected }
        return now.types != types || snapshot == PasteboardSnapshot() ? .unsettled : .content(snapshot)
    }
    func types(expecting count: Int) async -> Set<String>? {
        await withCheckedContinuation { done in
            queue.async {
                let types = self.types(self.pasteboard.pasteboardItems ?? [])
                done.resume(returning: self.pasteboard.changeCount == count ? types : nil)
            }
        }
    }
    /// 有的标记只在整块剪贴板的类型里，有的只在某个条目里。
    private func types(_ items: [NSPasteboardItem]) -> Set<String> { Set((pasteboard.types ?? []).map(\.rawValue) + items.flatMap(\.types).map(\.rawValue)) }
    private func header(_ items: [NSPasteboardItem]) -> PasteboardHeader {
        let source = NSPasteboard.PasteboardType("org.nspasteboard.source"), types = types(items)
        // 有机密标记时连来源也不读。
        return PasteboardHeader(types: types, declaredSource: types.isDisjoint(with: Screening.marks) && types.contains(source.rawValue) ? pasteboard.string(forType: source) : nil)
    }
    func write(_ items: [PasteboardWrite]) async -> Int? {
        await withCheckedContinuation { done in
            queue.async {
                let ready = items.map { item in
                    let new = NSPasteboardItem()
                    for (type, data) in item.data { new.setData(data, forType: .init(type)) }
                    return new
                }
                // 自己写入后的计数就是清空时给的那个，写条目不再加。
                let count = self.pasteboard.clearContents()
                done.resume(returning: self.pasteboard.writeObjects(ready) ? count : nil)
            }
        }
    }
    /// 「从其他 App 粘贴」那一页；系统不认识后面的锚点时停在「隐私与安全性」。
    @MainActor func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Pasteboard")!)
    }
}
