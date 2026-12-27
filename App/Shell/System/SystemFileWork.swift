import AppKit
import AppWords
import Contracts
import Synchronization

/// 要别的应用或系统菜单出面的几步。测试换成只记录的替身。
@MainActor protocol WorkDesk: AnyObject {
    /// 能打开它的全部应用，与双击会用的那个。
    func applications(toOpen file: URL) -> (all: [URL], usual: URL?)
    func application(_ bundleID: String) -> URL?
    func open(_ item: URL, with application: URL) async throws
    func showInfo(_ file: URL) -> Bool
    /// 用户选了或关掉菜单后才返回；Task 被取消时收起菜单。没有地方可弹时返回 false。
    func share(_ file: URL) async -> Bool
}

/// 能力 `.fileWork`。全应用一份，不留任何状态。
@MainActor final class SystemFileWork {
    private let desk: any WorkDesk, mover: FileMover
    init(desk: any WorkDesk, steps: DiskSteps = DiskSteps()) { self.desk = desk; mover = FileMover(steps: steps) }

    func service(for owner: Owner) -> any FileWork { Door(center: self, owner: owner) }

    private func applications(_ file: URL, _ owner: Owner) -> [URL] {
        guard owner.isActive else { return [] }
        let (all, usual) = desk.applications(toOpen: file)
        var seen: Set<String> = []
        return ((usual.map { [$0] } ?? []) + all).filter { seen.insert($0.path).inserted }
    }
    private func open(_ item: URL, _ application: URL, _ owner: Owner) async throws(ActionError) {
        try owner.checkActive()
        try Self.checkExists(item)
        guard FileManager.default.fileExists(atPath: application.path) else { throw .failed(.file, tr("「\(FileManager.default.displayName(atPath: application.path))」不在了")) }
        do { try await desk.open(item, with: application) } catch { throw .failed(.file, tr("打不开「\(item.lastPathComponent)」")) }
    }
    private func openTerminal(_ folder: URL, _ application: URL?, _ owner: Owner) async throws(ActionError) {
        try owner.checkActive()
        try Self.checkExists(folder)
        // 只交文件夹。交文件过去，终端会把它当脚本执行。
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { throw .failed(.file, tr("只能在终端打开文件夹")) }
        guard let application = application ?? desk.application("com.apple.Terminal") else { throw .failed(.file, tr("找不到「终端」")) }
        try await open(folder, application, owner)
    }
    private func showInfo(_ file: URL, _ owner: Owner) throws(ActionError) {
        try owner.checkActive()
        try Self.checkExists(file)
        guard desk.showInfo(file) else { throw .failed(.file, tr("没有打开简介")) }
    }
    private func share(_ file: URL, _ owner: Owner) async throws(ActionError) {
        try owner.checkActive()
        try Self.checkExists(file)
        let isShown = await owner.untilRevoked { [desk] in await desk.share(file) }
        guard owner.isActive, !Task.isCancelled else { throw .cancelled }
        guard isShown else { throw .failed(.file, tr("没有打开分享菜单")) }
    }
    private static func checkExists(_ file: URL) throws(ActionError) {
        guard FileManager.default.fileExists(atPath: file.path) else { throw .failed(.file, tr("文件不在原处了")) }
    }

    /// 改磁盘的都从这里走。不用 `owner.run`：它在做完之后还会看一次取消与停用，已经移走的文件会被报成「取消」，撤销就无从谈起。
    /// 这里由 `work` 自己在动手前那一刻判定，过了那一刻就如实返回结果。放在自己的线程上：盘不答复时不占住并发池。
    private func run<Value: Sendable>(_ purpose: String, _ owner: Owner,
                                      _ work: @escaping @Sendable (Stop) throws(ActionError) -> Value) async throws(ActionError) -> Value {
        try owner.checkActive()
        let stop = Stop(), hold = owner.ledger.hold(label: purpose, for: owner), revoked = owner.onRevoke { stop.stop() }
        defer { revoked.cancel(); hold.release() }
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<Result<Value, ActionError>, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    do throws(ActionError) { done.resume(returning: .success(try work(stop))) } catch { done.resume(returning: .failure(error)) }
                }
            }
        } onCancel: { stop.stop() }
        if case .failure(.cancelled) = result { try owner.checkActive() }
        return try result.get()
    }

    private final class Door: FileWork {
        let center: SystemFileWork, owner: Owner
        init(center: SystemFileWork, owner: Owner) { self.center = center; self.owner = owner }
        func applications(toOpen file: URL) -> [URL] { center.applications(file, owner) }
        func open(_ file: URL, with application: URL) async throws(ActionError) { try await center.open(file, application, owner) }
        func openTerminal(at folder: URL, with application: URL?) async throws(ActionError) { try await center.openTerminal(folder, application, owner) }
        func showInfo(_ file: URL) async throws(ActionError) { try center.showInfo(file, owner) }
        func share(_ file: URL) async throws(ActionError) { try await center.share(file, owner) }
        func trash(_ file: FileStamp) async throws(ActionError) -> FileStamp {
            try await center.run(tr("移到废纸篓"), owner) { [mover = center.mover] stop throws(ActionError) in try mover.trash(file, stop) }
        }
        func move(_ file: FileStamp, to destination: URL) async throws(ActionError) -> FileMove {
            try await center.run(tr("移动文件"), owner) { [mover = center.mover] stop throws(ActionError) in try mover.move(file, to: destination, stop) }
        }
        func copy(_ file: FileStamp, to destination: URL) async throws(ActionError) -> FileStamp {
            try await center.run(tr("复制文件"), owner) { [mover = center.mover] stop throws(ActionError) in try mover.copy(file, to: destination, stop) }
        }
    }
}

/// 取消的标记。文件操作跑在普通线程上，看不到 `Task.isCancelled`。
final class Stop: Sendable {
    private let flag = Atomic(false)
    func stop() { flag.store(true, ordering: .releasing) }
    var isStopped: Bool { flag.load(ordering: .acquiring) }
    func check() throws(ActionError) { if isStopped { throw .cancelled } }
}

/// 真正动磁盘的四步，前三步返回 errno，0 是成功。测试换掉其中一两步，造出途中被换、放不进废纸篓这些平时等不到的情形。
struct DiskSteps: Sendable {
    /// 去处已经有东西就失败的改名。
    var place: @Sendable (_ from: String, _ to: String) -> Int32 = { renamex_np($0, $1, UInt32(RENAME_EXCL)) == 0 ? 0 : errno }
    /// 会换掉去处的改名。只用来换掉自己占的位置，和只改大小写。
    var replace: @Sendable (_ from: String, _ to: String) -> Int32 = { rename($0, $1) == 0 ? 0 : errno }
    /// 复制一个文件或链接，连同扩展属性与权限。链接照链接复制。
    var copy: @Sendable (_ from: String, _ to: String, _ stop: Stop) -> Int32 = { from, to, stop in
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        let watch: copyfile_callback_t = { _, _, _, _, _, stop in
            stop.map { Unmanaged<Stop>.fromOpaque($0).takeUnretainedValue().isStopped } == true ? COPYFILE_QUIT : COPYFILE_CONTINUE
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(watch, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(stop).toOpaque())
        return copyfile(from, to, state, copyfile_flags_t(COPYFILE_CLONE)) == 0 ? 0 : errno
    }
    /// 返回它在废纸篓里的位置。
    var trash: @Sendable (URL) throws -> URL = {
        var place: NSURL?
        try FileManager.default.trashItem(at: $0, resultingItemURL: &place)
        return place as URL? ?? $0
    }
}

extension FileStamp {
    /// 看磁盘上现在是哪一个。链接看它自己，不跟过去；看不到就是 nil。
    init?(at url: URL) {
        guard let info = look(url.path) else { return nil }
        self.init(url: url, info)
    }
    fileprivate init(url: URL, _ info: stat) { self.init(url: url, device: UInt64(UInt32(bitPattern: info.st_dev)), inode: info.st_ino) }
    fileprivate func matches(_ info: stat) -> Bool { let now = FileStamp(url: url, info); return now.device == device && now.inode == inode }
}
/// 失败时原因在 errno 里。
private func look(_ path: String) -> stat? { var info = stat(); return lstat(path, &info) == 0 ? info : nil }
private func isSame(_ a: stat, _ b: stat) -> Bool { a.st_dev == b.st_dev && a.st_ino == b.st_ino }
private func resolve(_ path: String) -> String? {
    guard let real = realpath(path, nil) else { return nil }
    defer { free(real) }
    return String(cString: real)
}
private func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
/// 里面的全部名称。不用 `FileManager`：它不列「._」开头的，复制时会不声不响地漏掉。
private func entries(_ path: String) -> [String]? {
    guard let folder = opendir(path) else { return nil }
    defer { closedir(folder) }
    var names: [String] = []
    while true {
        errno = 0
        guard let entry = readdir(folder) else { return errno == 0 ? names : nil }
        let name = String(cString: UnsafeRawPointer(entry).advanced(by: MemoryLayout<dirent>.offset(of: \.d_name)!).assumingMemoryBound(to: CChar.self))
        if name != ".", name != ".." { names.append(name) }
    }
}
/// 存不了扩展属性的盘把「名称」的那些放在旁边的「._名称」里。给出后者，返回前者；不是这种名称就是 nil。这种盘不分大小写，所以都换成小写来比。
private func mate(_ path: String) -> String? {
    let name = (path as NSString).lastPathComponent
    return name.hasPrefix("._") ? (path.dropLast(name.count) + name.dropFirst(2)).lowercased() : nil
}
extension stat {
    fileprivate var type: mode_t { st_mode & S_IFMT }
    fileprivate var isFolder: Bool { type == S_IFDIR }
    /// 访达里的「锁定」，还有只能追加的。改名、移动都会被系统挡下。
    fileprivate var isLocked: Bool { st_flags & Self.locks != 0 }
    fileprivate static let locks = UInt32(UF_IMMUTABLE | UF_APPEND | SF_IMMUTABLE | SF_APPEND)
}

/// 移到废纸篓、移动与复制的规矩：不覆盖、认得准才动、不留半份。都在后台线程上执行。
struct FileMover: Sendable {
    var steps = DiskSteps()
    private enum Verb { case move, copy }
    /// 源里的一项。复制前记下，复制后再看一遍，有一样变了就作废。
    private struct Item {
        /// 相对于源的位置，以斜杠开头；源自己是空的。
        let path: String, info: stat
        func isUnchanged(_ now: stat) -> Bool {
            isSame(now, info) && now.st_size == info.st_size && now.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec && now.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec
        }
    }
    private struct Target { let path: String, folder: String, device: dev_t }

    func trash(_ file: FileStamp, _ stop: Stop) throws(ActionError) -> FileStamp {
        let info = try check(file), name = file.url.lastPathComponent
        if info.isLocked { throw Self.locked(file) }
        try stop.check()
        let place: URL
        do { place = try steps.trash(file.url) } catch {
            if (error as? CocoaError)?.code == .featureUnsupported { throw .failed(.file, tr("这个磁盘没有废纸篓")) }
            let chain = sequence(first: error as NSError) { $0.userInfo[NSUnderlyingErrorKey] as? NSError }.prefix(5)
            let isDenied = chain.contains { $0.domain == NSPOSIXErrorDomain && [EPERM, EACCES, EROFS].contains(Int32($0.code)) || $0.domain == NSCocoaErrorDomain && $0.code == CocoaError.fileWriteNoPermission.rawValue }
            throw isDenied ? Self.denied([parent(file.url.path)], or: tr("没能把「\(name)」移到废纸篓")) : .failed(.file, tr("没能把「\(name)」移到废纸篓"))
        }
        // 废纸篓里可能看不到。移进去是同一个盘上的改名，还是那一个，照样能凭它认。
        return FileStamp(at: place) ?? FileStamp(url: place, device: file.device, inode: file.inode)
    }

    func move(_ file: FileStamp, to destination: URL, _ stop: Stop) throws(ActionError) -> FileMove {
        let info = try check(file), from = file.url.path
        if info.isLocked { throw Self.locked(file) }
        let target = try target(destination, for: file, info)
        if resolve(parent(from)) == target.folder, file.url.lastPathComponent == destination.lastPathComponent { throw .failed(.file, tr("「\(destination.lastPathComponent)」已经在这里了")) }
        try stop.check()
        if target.device == info.st_dev {
            let code = settle(from, target.path, isFolder: info.isFolder)
            if code == 0 { return FileMove(file: try stamp(target, destination)) }
            if code != EXDEV { throw explain(code, .move, from, target, isRename: true) }
        }
        let items = try duplicate(from, info, to: target, .move, stop)
        // 从这里起副本已经是正式的了：后面不论怎样都留着它。
        let moved = try stamp(target, destination)
        guard look(from) != nil else { return FileMove(file: moved) }
        guard isUnchanged(from, items), (try? steps.trash(file.url)) != nil else { return FileMove(file: moved, original: file) }
        return FileMove(file: moved)
    }

    func copy(_ file: FileStamp, to destination: URL, _ stop: Stop) throws(ActionError) -> FileStamp {
        let info = try check(file), target = try target(destination, for: file, info)
        _ = try duplicate(file.url.path, info, to: target, .copy, stop)
        return try stamp(target, destination)
    }

    // MARK: 动手之前

    private func check(_ file: FileStamp) throws(ActionError) -> stat {
        guard let info = look(file.url.path) else {
            if [EPERM, EACCES].contains(errno) { throw .failed(.file, tr("没有权限读取「\(Self.name(parent(file.url.path)))」")) }
            throw .failed(.file, tr("文件不在原处了"))
        }
        guard file.matches(info) else { throw .failed(.file, tr("「\(file.url.lastPathComponent)」已经不是原来那个了")) }
        return info
    }
    /// 去处所在的文件夹先换成真实路径，之后都在那里动手，途中链接改指别处也不受影响。
    private func target(_ destination: URL, for file: FileStamp, _ info: stat) throws(ActionError) -> Target {
        let name = destination.lastPathComponent, asked = parent(destination.path)
        errno = 0
        guard !["", "/", ".", ".."].contains(name) else { throw .failed(.file, tr("名称不能用")) }
        guard let folder = resolve(asked), let place = look(folder), place.isFolder else {
            if [EPERM, EACCES].contains(errno) { throw .failed(.file, tr("没有权限读取「\(Self.name(asked))」")) }
            throw .failed(.file, tr("「\(Self.name(asked))」不在了"))
        }
        if info.isFolder {
            // 逐级比是不是同一个，不比路径文字：同一个文件夹可以有几种写法。系统只拦同盘移动，复制进自己里面会一直抄到磁盘写满。
            var here = folder
            while true {
                guard let now = look(here) else { throw .failed(.file, tr("没有权限读取「\(Self.name(here))」")) }
                if file.matches(now) { throw .failed(.file, tr("不能放进它自己里面")) }
                if here == "/" { break }
                here = parent(here)
            }
        }
        return Target(path: folder == "/" ? "/" + name : folder + "/" + name, folder: folder, device: place.st_dev)
    }
    private func stamp(_ target: Target, _ destination: URL) throws(ActionError) -> FileStamp {
        guard let info = look(target.path) else { throw .failed(.file, tr("「\(destination.lastPathComponent)」刚放好就不见了")) }
        return FileStamp(url: destination, info)
    }

    // MARK: 不覆盖的改名

    private func settle(_ from: String, _ to: String, isFolder: Bool) -> Int32 {
        let code = steps.place(from, to)
        guard code == ENOTSUP else { return code }
        // 这种盘（如 exFAT）只会覆盖。只改大小写时去处就是它自己，占不了位。
        if let old = look(from), let new = look(to), isSame(old, new), resolve(parent(from)) == parent(to),
           (from as NSString).lastPathComponent.compare((to as NSString).lastPathComponent, options: .caseInsensitive) == .orderedSame { return steps.replace(from, to) }
        // 先占一个空的，占不上就是同名；占上了再换进去。
        var mine = stat()
        if isFolder {
            guard mkdir(to, 0o700) == 0 else { return errno }
            guard lstat(to, &mine) == 0 else { return errno }
        } else {
            let file = open(to, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
            guard file >= 0 else { return errno }
            fstat(file, &mine)
            close(file)
        }
        func isStillMine() -> Bool { look(to).map { isSame($0, mine) && (isFolder || $0.type == S_IFREG && $0.st_size == 0) } ?? false }
        guard isStillMine() else { return EEXIST }
        let swapped = steps.replace(from, to)
        // 里面有了东西的文件夹 `rmdir` 删不掉，正合适。
        if swapped != 0, isStillMine() { _ = isFolder ? rmdir(to) : unlink(to) }
        return swapped
    }

    // MARK: 复制

    /// 先写成目标旁边的临时名，逐项核对过、源也没有变，才改成正式名。返回源的清单。
    private func duplicate(_ from: String, _ root: stat, to target: Target, _ verb: Verb, _ stop: Stop) throws(ActionError) -> [Item] {
        // 只为早点说；真正拦住覆盖的是最后那次改名。
        if look(target.path) != nil { throw explain(EEXIST, verb, from, target) }
        let items = try list(from, root, verb, stop)
        // 这种盘会把「名称」的附加信息写进「._名称」，用户自己的那个就被换掉了，大小还可能一样，事后核对不出来。
        if !keepsAttributes(target.folder) {
            let paths = Set(items.map { $0.path.lowercased() })
            if let split = items.first(where: { mate($0.path).map(paths.contains) ?? false }) {
                let name = (split.path as NSString).lastPathComponent
                throw .failed(.file, tr("这个磁盘不能同时存下「\(name.dropFirst(2))」和「\(name)」"))
            }
        }
        let part = (target.folder == "/" ? "" : target.folder) + "/.Popdo-\(UUID().uuidString).partial"
        var isLoosened = false
        do throws(ActionError) {
            try fill(part, from, items, verb, target, stop)
            // 对不上时先看源变了没有：变了就照实说变了，不说成没有复制完整。
            let compared = Result { () throws(ActionError) in try compare(part, from, items, stop) }
            try stop.check()
            guard isUnchanged(from, items) else { throw Self.changed(from, verb) }
            try compared.get()
            try stop.check()
            var code = settle(part, target.path, isFolder: root.isFolder)
            // 照抄来的锁定与「不许删除」的权限连改名也挡，先去掉，放好以后再补上。
            if code == EPERM || code == EACCES { loosen(part); isLoosened = true; code = settle(part, target.path, isFolder: root.isFolder) }
            guard code == 0 else { throw explain(code, verb, from, target) }
        } catch {
            discard(part, items)
            throw error
        }
        if isLoosened {
            copyfile(from, target.path, nil, copyfile_flags_t(COPYFILE_ACL | COPYFILE_NOFOLLOW))
            if root.isLocked, let now = look(target.path) { lchflags(target.path, now.st_flags | root.st_flags & UInt32(UF_IMMUTABLE | UF_APPEND)) }
        }
        return items
    }
    /// 上级总在它里面的东西之前。
    private func list(_ from: String, _ root: stat, _ verb: Verb, _ stop: Stop) throws(ActionError) -> [Item] {
        var items = [Item(path: "", info: root)], next = 0
        let isSplit = root.isFolder && !keepsAttributes(from)
        while next < items.count {
            try stop.check()
            let item = items[next]; next += 1
            guard item.info.isFolder else {
                guard [S_IFREG, S_IFLNK].contains(item.info.type) else { throw .failed(.file, tr("「\(((from + item.path) as NSString).lastPathComponent)」不能复制")) }   // 管道、套接字：打开它会一直等
                continue
            }
            guard let names = entries(from + item.path) else {
                throw look(from + item.path) == nil ? Self.changed(from, verb) : .failed(.file, tr("没有权限读取「\(Self.name(from + item.path))」"))
            }
            // 系统拆出来的「._名称」，复制那个文件时已经带上，再照抄一份会多出来，到了同类的盘还会撞名。文件夹不会是拆出来的。
            let own = isSplit ? Set(names.map { $0.lowercased() }) : []
            for name in names {
                guard let info = look(from + item.path + "/" + name) else { throw Self.changed(from, verb) }
                if isSplit, info.type == S_IFREG, let mate = mate(name), own.contains(mate) { continue }
                items.append(Item(path: item.path + "/" + name, info: info))
            }
        }
        return items
    }
    private func fill(_ part: String, _ from: String, _ items: [Item], _ verb: Verb, _ target: Target, _ stop: Stop) throws(ActionError) {
        for item in items {
            try stop.check()
            let code = item.info.isFolder ? (mkdir(part + item.path, 0o700) == 0 ? 0 : errno) : steps.copy(from + item.path, part + item.path, stop)
            if code != 0 { try stop.check(); throw explain(code, verb, from + item.path, target, isReading: !item.info.isFolder) }
        }
        // 文件夹的权限与时间最后从里往外补：只读的先补上就放不进东西，放进东西又会改掉时间。
        for item in items.reversed() where item.info.isFolder {
            guard copyfile(from + item.path, part + item.path, nil, copyfile_flags_t(COPYFILE_METADATA | COPYFILE_NOFOLLOW)) == 0 else { throw explain(errno, verb, from + item.path, target) }
        }
    }
    /// 照源的清单到副本里逐项找。多出来的不管：有的盘会自己加「._名称」。
    private func compare(_ part: String, _ from: String, _ items: [Item], _ stop: Stop) throws(ActionError) {
        for item in items {
            try stop.check()
            let old = from + item.path, new = part + item.path, name = (old as NSString).lastPathComponent
            guard let info = look(new), info.type == item.info.type, info.type != S_IFREG || info.st_size == item.info.st_size,
                  info.type != S_IFLNK || (try? FileManager.default.destinationOfSymbolicLink(atPath: old)) == (try? FileManager.default.destinationOfSymbolicLink(atPath: new)),
                  let wanted = attributes(old) else { throw .failed(.file, tr("「\(name)」没有复制完整")) }
            let got = attributes(new) ?? [:]
            guard wanted.allSatisfy({ got[$0.key] == $0.value }) else { throw .failed(.file, tr("这个磁盘存不下「\(name)」的附加信息")) }
        }
    }
    private func isUnchanged(_ from: String, _ items: [Item]) -> Bool { items.allSatisfy { item in look(from + item.path).map(item.isUnchanged) ?? false } }
    /// 只清自己这一份，名称里的编号别人不会有。
    private func discard(_ part: String, _ items: [Item]) {
        for item in items where look(part + item.path) != nil {
            loosen(part + item.path)
            if item.info.isFolder { chmod(part + item.path, 0o700) }
        }
        try? FileManager.default.removeItem(atPath: part)
    }
    /// 去掉锁定与逐条的权限，不然改不了名，也删不掉。
    private func loosen(_ path: String) {
        guard let info = look(path) else { return }
        if info.isLocked { lchflags(path, info.st_flags & ~stat.locks) }
        if let none = acl_init(1) { acl_set_link_np(path, ACL_TYPE_EXTENDED, none); acl_free(UnsafeMutableRawPointer(none)) }
    }

    /// 这几项由系统自己写，写不写得上、值是多少都不由我们，不算丢了东西。
    private static let systemAttributes: Set<String> = ["com.apple.macl", "com.apple.provenance", "com.apple.quarantine"]
    private func attributes(_ path: String) -> [String: Data]? {
        let size = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        // 存不了扩展属性的盘上，「._名称」自己不许有，问它就答不允许。
        guard size >= 0 else { return errno == ENOTSUP || errno == EPERM && mate(path) != nil ? [:] : nil }
        var names = [UInt8](repeating: 0, count: size)
        let length = names.withUnsafeMutableBytes { listxattr(path, $0.baseAddress?.assumingMemoryBound(to: CChar.self), size, XATTR_NOFOLLOW) }
        guard length >= 0 else { return nil }
        var all: [String: Data] = [:]
        for name in names.prefix(length).split(separator: 0).map({ String(decoding: $0, as: UTF8.self) }) where !Self.systemAttributes.contains(name) {
            let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
            guard size >= 0 else { return nil }
            var value = Data(count: size)
            guard value.withUnsafeMutableBytes({ getxattr(path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }) == size else { return nil }
            all[name] = value
        }
        return all
    }
    /// 盘自己存得下扩展属性。
    private func keepsAttributes(_ path: String) -> Bool {
        var volume = statfs()
        guard statfs(path, &volume) == 0 else { return true }
        let mount = withUnsafeBytes(of: &volume.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        struct Reply { var length: UInt32 = 0, capabilities = vol_capabilities_attr_t() }
        var wanted = attrlist(), reply = Reply()
        wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        wanted.volattr = attrgroup_t(bitPattern: Int32(truncatingIfNeeded: ATTR_VOL_INFO)) | attrgroup_t(ATTR_VOL_CAPABILITIES)
        guard getattrlist(mount, &wanted, &reply, MemoryLayout<Reply>.size, 0) == 0 else { return true }
        return reply.capabilities.capabilities.1 & reply.capabilities.valid.1 & UInt32(VOL_CAP_INT_EXTENDED_ATTR) != 0
    }

    // MARK: 说清楚哪里不行

    private static func name(_ path: String) -> String { FileManager.default.displayName(atPath: path) }
    private static func locked(_ file: FileStamp) -> ActionError { .failed(.file, tr("「\(file.url.lastPathComponent)」已锁定")) }
    private static func changed(_ from: String, _ verb: Verb) -> ActionError {
        let name = (from as NSString).lastPathComponent
        return .failed(.file, verb == .move ? tr("「\(name)」刚刚有变化，没有移动") : tr("「\(name)」刚刚有变化，没有复制"))
    }
    /// 系统只说「不允许」，不说是哪一头，所以逐个去试。
    private static func denied(_ folders: [String], or otherwise: String) -> ActionError {
        for folder in folders {
            if access(folder, W_OK) != 0 { return .failed(.file, errno == EROFS ? tr("「\(name(folder))」所在的磁盘是只读的") : tr("没有权限改动「\(name(folder))」")) }
            // 没有得到系统授权的文件夹（如「文稿」），权限位看着正常，打开才知道。
            guard let opened = opendir(folder) else { return .failed(.file, tr("没有权限改动「\(name(folder))」")) }
            closedir(opened)
        }
        return .failed(.file, otherwise)
    }
    private func explain(_ code: Int32, _ verb: Verb, _ from: String, _ target: Target, isReading: Bool = false, isRename: Bool = false) -> ActionError {
        let name = (from as NSString).lastPathComponent
        switch code {
        case EEXIST where look(target.path) != nil, ENOTEMPTY: return .failed(.file, tr("「\(Self.name(target.folder))」里已有同名文件"))
        case ENOSPC, EDQUOT: return .failed(.diskFull, verb == .move ? tr("磁盘空间不足，没有移动") : tr("磁盘空间不足，没有复制"))
        case EFBIG: return .failed(.file, tr("「\(name)」太大，这个磁盘存不下"))
        case ENAMETOOLONG: return .failed(.file, tr("名称太长"))
        case ENOENT: return look(from) == nil ? Self.changed(from, verb) : .failed(.file, tr("「\(Self.name(target.folder))」不在了"))
        case EPERM, EACCES, EROFS:
            if isReading, code != EROFS {
                let file = open(from, O_RDONLY | O_NONBLOCK | O_SYMLINK)
                guard file >= 0 else { return .failed(.file, tr("没有权限读取「\(Self.name(parent(from)))」里的「\(name)」")) }
                close(file)
            }
            // 只读的文件夹换上级时要改它自己。
            let itself = look(from)?.isFolder == true ? [from] : []
            return Self.denied(isRename ? [target.folder, parent(from)] + itself : [target.folder], or: verb == .move ? tr("没有权限移动「\(name)」") : tr("没有权限复制「\(name)」"))
        default: return .failed(.file, verb == .move ? tr("没能移动「\(name)」") : tr("没能复制「\(name)」"))
        }
    }
}

/// 系统的「打开方式」、访达的「显示简介」与分享菜单。
@MainActor final class SystemWorkDesk: WorkDesk {
    private let focus: FocusKeeper
    /// 菜单收起后系统还要用它把东西交出去，留到下一次分享。
    private var sharing: Sharing?
    init(focus: FocusKeeper) { self.focus = focus }

    func applications(toOpen file: URL) -> (all: [URL], usual: URL?) { (NSWorkspace.shared.urlsForApplications(toOpen: file), NSWorkspace.shared.urlForApplication(toOpen: file)) }
    func application(_ bundleID: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    /// 与 `SystemFileDesk` 一样，是把用户带去别的应用，结束时不把焦点抢回来。
    func open(_ item: URL, with application: URL) async throws {
        let hold = focus.hold()
        do { _ = try await NSWorkspace.shared.open([item], withApplicationAt: application, configuration: .init()) } catch { hold.end(); throw error }
        hold.end(returning: false)
    }

    func showInfo(_ file: URL) -> Bool {
        let board = Self.board(for: file), hold = focus.hold()
        defer { board.releaseGlobally() }
        let isShown = NSPerformService("Finder/Show Info", board)
        hold.end(returning: !isShown)
        return isShown
    }
    /// 自己建的，不碰用户的剪贴板。服务登记的是旧的文件名类型，两种都放。
    static func board(for file: URL) -> NSPasteboard {
        let board = NSPasteboard.withUniqueName(), names = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        board.declareTypes([names, .fileURL], owner: nil)
        board.setPropertyList([file.path], forType: names)
        board.setString(file.absoluteString, forType: .fileURL)
        return board
    }

    func share(_ file: URL) async -> Bool {
        guard let view = NSApp.keyWindow?.contentView, !Task.isCancelled else { return false }
        let sharing = Sharing(file)
        self.sharing = sharing
        await withTaskCancellationHandler { await sharing.show(under: view) } onCancel: { Task { @MainActor in sharing.close() } }
        return true
    }
    @MainActor private final class Sharing: NSObject, @MainActor NSSharingServicePickerDelegate {
        private let picker: NSSharingServicePicker
        private var done: CheckedContinuation<Void, Never>?, isClosed = false
        init(_ file: URL) { picker = NSSharingServicePicker(items: [file]); super.init(); picker.delegate = self }
        func show(under view: NSView) async {
            await withCheckedContinuation { done in
                self.done = done
                // 从运行循环里弹，不从主线程任务里弹：菜单若自己转一层事件循环，后者会把全部 `@MainActor` 任务一起冻住。
                RunLoop.main.perform(inModes: [.common]) { [weak view] in
                    MainActor.assumeIsolated {
                        guard !self.isClosed, let view, view.window != nil else { self.finish(); return }
                        self.picker.show(relativeTo: view.bounds, of: view, preferredEdge: view.isFlipped ? .maxY : .minY)
                    }
                }
            }
        }
        func close() { isClosed = true; picker.close(); finish() }
        private func finish() { done?.resume(); done = nil }
        func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) { finish() }
    }
}
