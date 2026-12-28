import Contracts
import Foundation
import SearchCommon
import Words

/// 一行文件或文件夹能做的事（规格第 4 节）。执行之前由面板先复核，这里不再看一遍；改磁盘的另由 `.fileWork` 凭文件戳认。
@MainActor final class FileActions {
    /// 「显示简介」靠访达自带的系统服务，还没有在真机上试过调不调得起。试成了改成 true。
    static let hasTriedInfo = false
    /// 分享菜单还没有在真机上试过：贴着面板弹不弹得出来、关掉后键盘回不回得来。试成了改成 true。
    static let hasTriedShare = false
    var listsInfo = hasTriedInfo, listsShare = hasTriedShare
    var mounts: () -> [Mount] = Mount.all
    /// 在这里改名、移动了一个，撤销时再反过来报一次：存着它位置的都跟着改。
    var moved: @MainActor (_ old: String, _ new: String) async -> Void = { _, _ in }

    private let context: ComponentContext, lane: DiskLane
    private lazy var hasWork = (try? context.service(.fileWork)) != nil
    init(_ context: ComponentContext, _ lane: DiskLane) { self.context = context; self.lane = lane }

    /// 一批结果共用：哪些位置不许动，哪些盘是只读的，图片与影片能交给谁。
    struct Site { let fixed: FixedPlaces, readOnly: Set<UInt64>, receivers: Receivers }
    /// - Parameter roots: 已添加的目录都在哪里。
    func site(roots: [String]) -> Site {
        let mounts = mounts()
        return Site(fixed: FixedPlaces(roots: roots, mounts: mounts.map(\.path)), readOnly: Set(mounts.lazy.filter(\.isReadOnly).map(\.device)), receivers: Receivers(context))
    }

    typealias Change = @MainActor @Sendable () async throws(ActionError) -> SearchOutcome
    /// 次序、分组与按键照画板 BaseSearchFileActions、BaseSearchActionStates、SearchImage。
    /// - Parameters:
    ///   - enter: 进入这个文件夹。不是文件夹时不用给。
    ///   - choose: 正在「换个目录…」时，选定它。
    ///   - pin: 固定，或取消固定。
    ///   - alias: 设置别名，只给文件夹。
    ///   - add: 添加到搜索目录，只给被内置规则略过的。
    ///   - parent: 看所在的文件夹。
    func list(_ hit: FileHit, at site: Site, enter: SearchResult.Action.Effect? = nil, choose: SearchResult.Action.Effect? = nil, pin: SearchResult.Action? = nil, alias: SearchResult.Action? = nil, add: Change? = nil, parent: SearchResult.Action? = nil) -> [SearchResult.Action] {
        // 链接照它指向的算是不是文件夹；要动磁盘的那几项，位置与两个号都是链接自己的，不碰它指着的。
        let name = hit.name, category = FileHit.category(of: name, hit.kind, leadsToFolder: hit.leadsToFolder), isFolder = category == .folders, path = hit.path
        // 一层里可能有上千行，多半一个动作也不会执行：位置与文件戳到执行时才拼，认人的那两个号仍是列出时记下的。
        @Sendable func url() -> URL { URL(filePath: path) }
        var actions: [SearchResult.Action] = []
        actions.reserveCapacity(23)
        if let choose { actions.append(.init(id: "here", title: RowWords.here, symbol: "magnifyingglass", effect: choose)) }
        actions.append(run("open", RowWords.open, isFolder ? "folder" : "doc", failure: RowWords.notOpened) { this throws(ActionError) in
            do throws(ActionError) { try await this.context.service(.files).open(url()) } catch {
                if case .failed = error, await this.isUnreadable(path) { throw .failed(.file, tr("没有权限打开这个文件")) }
                throw error
            }
        })
        // 平时面板自己认 ⌘↓，写在这里是为了动作层里看得见、按得动。
        if isFolder, let enter { actions.append(.init(id: "enter", title: RowWords.enter, symbol: "chevron.right", key: KeyCombo(125, .command), effect: enter)) }
        actions.append(run("preview", RowWords.preview, "eye", key: KeyCombo(49), failure: RowWords.notOpened) { this throws(ActionError) in try this.context.service(.files).preview(url()) })
        // 还在云端的不列：一点就要下载。照片图库这类包是文件夹，不算图片。
        let media = hit.kind == .file && !hit.isRemote ? FileType.of(name, .file) : nil, receivers = media.map(site.receivers.actions) ?? []
        for action in receivers {
            actions.append(run(action.id.rawValue, action.entryTitles[.resultPanel] ?? action.title, action.symbol, failure: action.failureTitle) { this throws(ActionError) in try await this.hand(url(), media, to: action) })
        }
        let rest = actions.count
        if hasWork {
            actions.append(.init(id: "openWith", title: RowWords.openWith, symbol: "a.square", key: KeyCombo(31, .command), failureTitle: RowWords.notOpened, effect: .submenu { [weak self] () throws(ActionError) in
                guard let self else { throw .stale }
                return try applications(for: url())
            }))
        }
        actions.append(run("reveal", RowWords.reveal, "folder", key: KeyCombo(36, .command), failure: RowWords.notOpened) { this throws(ActionError) in try this.context.service(.files).reveal([url()]) })
        if !receivers.isEmpty { actions[rest].startsGroup = true }
        if let parent { actions.append(parent) }
        if let pin { actions.append(pin) }
        if let alias { actions.append(alias) }
        if hasWork {
            actions.append(run("terminal", RowWords.terminal, "terminal", key: KeyCombo(17, [.option, .command]), failure: RowWords.notOpened) { this throws(ActionError) in
                try await this.context.service(.fileWork).openTerminal(at: isFolder ? url() : url().deletingLastPathComponent(), with: this.terminal())
            })
            if listsInfo { actions.append(run("info", RowWords.info, "info.circle", key: KeyCombo(34, .command)) { this throws(ActionError) in try await this.context.service(.fileWork).showInfo(url()) }) }
        }
        if let add { actions.append(.init(id: "addFolder", title: RowWords.addFolder, symbol: "plus", failureTitle: RowWords.notAdded, effect: .change(add), progressTitle: RowWords.addingFolder)) }

        actions.append(run("copyFile", RowWords.copyFile, "doc.on.doc", key: KeyCombo(8, .command), startsGroup: true, failure: RowWords.notCopied) { this throws(ActionError) in try await this.context.service(.clipboard).write(.file(FileRef(url(), grant: .searchResult))) })
        actions.append(run("copyPath", RowWords.copyPath, "doc.on.doc", key: KeyCombo(8, [.option, .command]), failure: RowWords.notCopied) { this throws(ActionError) in try await this.context.service(.clipboard).write(.text(path)) })
        actions.append(run("copyName", RowWords.copyName, "doc.on.doc", failure: RowWords.notCopied) { this throws(ActionError) in try await this.context.service(.clipboard).write(.text(name)) })
        if hasWork, listsShare { actions.append(run("share", RowWords.share, "square.and.arrow.up", opensWindow: true) { this throws(ActionError) in try await this.context.service(.fileWork).share(url()) }) }

        // 认不准是哪一个的，凡是要动磁盘的都不给。
        guard hasWork, let device = hit.device, let inode = hit.inode else { return actions }
        @Sendable func file() -> FileStamp { FileStamp(url: url(), device: device, inode: inode) }
        let first = actions.count
        // 应用不在这里挪动或删掉，那是卸载（规格「非目标」）。
        let isFixed = site.fixed.contains(path) || category == .apps
        if !isFixed {
            actions.append(.init(id: "rename", title: RowWords.rename, symbol: "pencil", failureTitle: RowWords.notRenamed, effect: .edit(renaming(file, name, isFolder: isFolder)), progressTitle: RowWords.renaming))
            if !site.readOnly.contains(device) { actions.append(change("move", RowWords.move, "arrow.forward.folder", progress: RowWords.moving, failure: RowWords.notMoved, opensWindow: true) { this throws(ActionError) in try await this.move(file()) }) }
        }
        actions.append(change("copy", RowWords.copy, "doc.on.doc", progress: RowWords.copying, failure: RowWords.notCopied, opensWindow: true) { this throws(ActionError) in try await this.copy(file()) })
        if !isFixed { actions.append(change("trash", RowWords.trash, "trash", key: KeyCombo(51, .command), needsLayer: true, progress: RowWords.trashing, failure: RowWords.notTrashed) { this throws(ActionError) in try await this.trash(file()) }) }
        actions[first].startsGroup = true
        return actions
    }

    private func run(_ id: String, _ title: String, _ symbol: String, key: KeyCombo? = nil, startsGroup: Bool = false, failure: String? = nil, icon: SearchResult.Icon? = nil, opensWindow: Bool = false,
                     _ body: @escaping @MainActor @Sendable (FileActions) async throws(ActionError) -> Void) -> SearchResult.Action {
        SearchResult.Action(id: id, title: title, symbol: symbol, key: key, failureTitle: failure, startsGroup: startsGroup, icon: icon, opensWindow: opensWindow, effect: .run { [weak self] () throws(ActionError) in
            guard let self else { throw .stale }
            try await body(self)
        })
    }
    private func change(_ id: String, _ title: String, _ symbol: String, key: KeyCombo? = nil, needsLayer: Bool = false, progress: String, failure: String, opensWindow: Bool = false,
                        _ body: @escaping @MainActor @Sendable (FileActions) async throws(ActionError) -> SearchOutcome) -> SearchResult.Action {
        SearchResult.Action(id: id, title: title, symbol: symbol, key: key, failureTitle: failure, needsLayer: needsLayer, opensWindow: opensWindow, effect: .change { [weak self] () throws(ActionError) in
            guard let self else { throw .stale }
            return try await body(self)
        }, progressTitle: progress)
    }

    // MARK: 图片与影片交给别的功能

    /// 能收文件的交文件，文件名才跟得过去；只收图片的先读出来，交完、没交成都放掉。
    private func hand(_ url: URL, _ media: FileType?, to action: ActionDescriptor) async throws(ActionError) {
        let handoff = try context.service(.handoff), file = FileRef(url, grant: .searchResult), input: Content
        if media == .movie { input = .video(file) } else if action.accepts.contains(.file) { input = .file(file) } else { input = .image(try await context.service(.imageFiles).load(file)) }
        defer { input.release() }
        try await handoff.perform(action.id, at: .resultPanel, input: input, version: nil, target: nil).release()
    }

    // MARK: 看磁盘

    func look(_ path: String) async -> FileLook? {
        guard let disk = try? context.service(.fileDisk) else { return nil }
        return await lane.run("look:\(path)") { disk.look(path) }
    }
    /// 看不到的多半是所在目录没有权限。
    private func isUnreadable(_ path: String) async -> Bool {
        switch await look(path) { case .found(let facts): !facts.isReadable; case .unknown: true; case .missing, nil: false }
    }
    /// 确实不在那里了，或已经是另一个。看不到的不算：废纸篓多半不让看。
    private func isGone(_ file: FileStamp) async -> Bool {
        switch await look(file.url.path) { case .missing: true; case .found(let facts): facts.device != file.device || facts.inode != file.inode; case .unknown, nil: false }
    }
    /// 文件夹给用户看的名称。iCloud 云盘这类在磁盘上的名称认不出来，要问系统。
    private func title(of folder: URL) async -> String {
        let path = folder.path, parent = (path as NSString).deletingLastPathComponent
        if path == FilePlaces.home || parent == FilePlaces.home, let step = FolderNames.steps(path).last { return step.title }
        return await lane.run(nil) { FileManager.default.displayName(atPath: path) } ?? folder.lastPathComponent
    }

    // MARK: 用别的应用打开

    /// 设置里选的；它不在了就用系统「终端」。
    private func terminal() async -> URL? {
        guard let chosen = FilesSettings.load(try? context.service(.preferences)).terminal, await look(chosen.path) != .missing else { return nil }
        return chosen
    }
    /// 展开时才查。默认的排第一，面板据此在行尾写「默认」。
    private func applications(for file: URL) throws(ActionError) -> [SearchResult.Action] {
        let found = try context.service(.fileWork).applications(toOpen: file)
        return found.map { application in
            let shown = FileManager.default.displayName(atPath: application.path), title = shown.lowercased().hasSuffix(".app") ? String(shown.dropLast(4)) : shown
            return run(application.path, title, "app", failure: tr("没有打开"), icon: .file(application)) { this throws(ActionError) in try await this.context.service(.fileWork).open(file, with: application) }
        } + [run("other", tr("选其他应用…"), "ellipsis", startsGroup: true, failure: tr("没有打开"), opensWindow: true) { this throws(ActionError) in
            let application = try await this.context.service(.files).pick(FilePick(kind: .application)).url
            try await this.context.service(.fileWork).open(file, with: application)
        }]
    }

    // MARK: 改名

    private func renaming(_ file: @escaping @Sendable () -> FileStamp, _ old: String, isFolder: Bool) -> SearchEdit {
        // 文件夹名称里的点不是后缀。
        func suffix(_ name: String) -> String { isFolder ? "" : (name as NSString).pathExtension }
        func place(_ name: String, _ file: FileStamp) -> URL { file.url.deletingLastPathComponent().appending(path: name, directoryHint: .notDirectory) }
        let ending = suffix(old), kept = ending.isEmpty ? old.endIndex : old.index(old.endIndex, offsetBy: -(ending.count + 1))
        return SearchEdit(text: old, selection: old.startIndex..<kept, validate: { [weak self] name in
            if let problem = Self.problem(in: name) { return problem }
            let file = file()
            guard case .found(let facts)? = await self?.look(place(name, file).path) else { return nil }
            // 只改大小写时，看到的就是它自己。同一个文件的另一个名称不算。
            let isItself = facts.device == file.device && facts.inode == file.inode && name.compare(old, options: .caseInsensitive) == .orderedSame
            return isItself ? nil : tr("已有同名文件")
        }, confirm: { name in
            switch (ending, suffix(name)) {
            case let (a, b) where a.lowercased() == b.lowercased(): nil
            case ("", let new): tr("要加上后缀 .\(new)？")
            case (_, ""): tr("要去掉后缀 .\(ending)？")
            case (_, let new): tr("后缀从 .\(ending) 改成 .\(new)？")
            }
        }, commit: { [weak self] name throws(ActionError) in
            guard let self else { throw .stale }
            let file = file(), moved = try await context.service(.fileWork).move(file, to: place(name, file)).file
            await self.moved(file.url.path, moved.url.path)
            return SearchOutcome(text: tr("已改名")) { () throws(ActionError) in
                try await self.moveBack(moved, to: file.url, still: tr("改不回去，它现在叫「\(name)」"), gone: tr("改不回去，它已经不在原处了"))
            }
        })
    }
    /// 名称本身能不能用。
    static func problem(in name: String) -> String? {
        if name.allSatisfy(\.isWhitespace) { return tr("名称不能是空的") }
        if name.contains("/") || name.contains(":") { return tr("名称里不能有 / 和 :") }
        if name == "." || name == ".." { return tr("名称不能用") }
        // 磁盘按 UTF-16 单位限长；按字节算会把八十几个汉字的名称误报成太长。限得更短的磁盘由改名那一步说。
        return name.utf16.count > Int(NAME_MAX) ? tr("名称太长") : nil
    }

    // MARK: 移动、复制、移到废纸篓

    /// 取消时窗口一关就抛出去，中间不等别的：面板凭这一刻判断用户还在不在这里。
    private func pickPlace(for file: FileStamp) async throws(ActionError) -> (folder: URL, place: URL) {
        let folder = try await context.service(.files).pick(FilePick(kind: .folder)).url
        return (folder, URL(filePath: (folder.path as NSString).appendingPathComponent(file.url.lastPathComponent), directoryHint: .notDirectory))
    }
    private func move(_ file: FileStamp) async throws(ActionError) -> SearchOutcome {
        let (folder, place) = try await pickPlace(for: file), moved = try await context.service(.fileWork).move(file, to: place), title = await title(of: folder)
        // 两份都在：原来那一行还能用，撤销只收掉多出来的那份。
        if moved.original != nil { return SearchOutcome(text: tr("已复制到「\(title)」，原件没能移走"), keepsRow: true, undo: discarding(moved.file, in: title)) }
        await self.moved(file.url.path, moved.file.url.path)
        return SearchOutcome(text: tr("已移动到「\(title)」")) { () throws(ActionError) in
            try await self.moveBack(moved.file, to: file.url, still: tr("放不回去，它还在「\(title)」"), gone: tr("放不回去，它已经不在「\(title)」了"), twice: tr("已放回原处，「\(title)」里还留着一份"))
        }
    }
    private func copy(_ file: FileStamp) async throws(ActionError) -> SearchOutcome {
        let (folder, place) = try await pickPlace(for: file), copy = try await context.service(.fileWork).copy(file, to: place), title = await title(of: folder)
        return SearchOutcome(text: tr("已复制到「\(title)」"), keepsRow: true, undo: discarding(copy, in: title))
    }
    private func trash(_ file: FileStamp) async throws(ActionError) -> SearchOutcome {
        let gone = try await context.service(.fileWork).trash(file)
        return SearchOutcome(text: tr("已移到废纸篓")) { () throws(ActionError) in
            try await self.moveBack(gone, to: file.url, still: tr("放不回去，它还在废纸篓"), gone: tr("放不回去，它已经不在废纸篓了"))
        }
    }
    /// 撤销：移回原处。放不回去时说它现在在哪。
    /// 几处撤销都直接握着本对象：没了它就什么也不做，会被当成已经撤销。
    private func moveBack(_ file: FileStamp, to old: URL, still: String, gone: String, twice: String = "") async throws(ActionError) {
        let back: FileMove
        do throws(ActionError) { back = try await context.service(.fileWork).move(file, to: old) } catch {
            guard case .failed = error else { throw error }
            throw .failed(.file, await isGone(file) ? gone : still)
        }
        await moved(file.url.path, old.path)
        if back.original != nil { throw .failed(.file, twice) }
    }
    /// 撤销复制：副本移到废纸篓，不直接删。
    private func discarding(_ copy: FileStamp, in title: String) -> @MainActor @Sendable () async throws(ActionError) -> Void {
        { () throws(ActionError) in
            do throws(ActionError) { _ = try await self.context.service(.fileWork).trash(copy) } catch {
                guard case .failed = error else { throw error }
                throw .failed(.file, await self.isGone(copy) ? tr("副本已经不在「\(title)」了") : tr("撤不掉，副本还在「\(title)」"))
            }
        }
    }
}

/// 图片与影片此刻能交给哪些功能，由它们自己登记：关着的不在，新加的自己出现。列到图片、影片时才问，一批只问一次。
@MainActor final class Receivers {
    private let context: ComponentContext
    private var known: [FileType: [ActionDescriptor]] = [:]
    init(_ context: ComponentContext) { self.context = context }
    /// 图片与影片分开问：都按文件问，两边的动作会混在一起。
    func actions(for media: FileType) -> [ActionDescriptor] {
        if let known = known[media] { return known }
        let kind: Content.Kind
        switch media { case .image: kind = .image; case .movie: kind = .video; default: return [] }
        let canLoad = (try? context.service(.imageFiles)) != nil
        let found = ((try? context.service(.handoff))?.actions(at: .resultPanel, for: kind, target: nil) ?? []).filter { media == .movie || canLoad || $0.accepts.contains(.file) }
        known[media] = found
        return found
    }
}

/// 挂着的一块盘。
struct Mount: Sendable, Equatable {
    var path: String, device: UInt64, isReadOnly: Bool
    /// 只取系统记着的那份，不去问盘：不答复的网络盘拖不住它。
    static func all() -> [Mount] {
        var disks = Array(repeating: statfs(), count: Int(max(0, getfsstat(nil, 0, MNT_NOWAIT))) + 4)   // 多留几个，免得正好又挂上一块
        let count = getfsstat(&disks, Int32(disks.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        return disks.prefix(Int(max(0, count))).map { disk in
            Mount(path: withUnsafeBytes(of: disk.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) },
                  device: UInt64(UInt32(bitPattern: disk.f_fsid.val.0)), isReadOnly: disk.f_flags & UInt32(MNT_RDONLY) != 0)
        }
    }
}

/// 不给改名、移动、移到废纸篓的位置：动了会坏掉一大片，或让已添加的目录找不着。一律不分大小写地比，宁可多拦。
final class FixedPlaces {
    /// 这几个与它们的全部上级，按所在的文件夹分开放。
    private var places: [String: Set<String>] = [:]
    /// 上一次问的文件夹：里面是不是全都不许动，不是的话哪几个名称不许。一层里可能有上千项，这一半只判一次。
    private var last: (folder: Substring, isWhole: Bool, names: Set<String>)?
    /// 直接放在这几个里面的。
    private static let parents = Set(["/", "/Users", "/Volumes", "/Library"].map(key) + ["", "/Mobile Documents", "/CloudStorage"].map { key(FilePlaces.home + "/Library" + $0) })
    private static let own = FolderNames.home.keys.map { FilePlaces.home + "/" + $0 } + [FilePlaces.home + "/.Trash"]
    /// 系统的，里面也不许动；后面几处是用户与应用放东西的，除外。
    private static let system = ["/system", "/usr", "/bin", "/sbin", "/dev", "/private"], open = ["/usr/local", "/private/tmp", "/private/var/folders"]

    init(roots: [String], mounts: [String]) {
        for path in roots + mounts + Self.own {
            var path = Self.key(path)
            while path != "/", !path.isEmpty, case let above = (path as NSString).deletingLastPathComponent, places[above, default: []].insert((path as NSString).lastPathComponent).inserted { path = above }
        }
    }
    func contains(_ path: String) -> Bool {
        guard path != "/", let slash = path.utf8.lastIndex(of: UInt8(ascii: "/")) else { return true }
        let folder = path[..<slash], known = last.flatMap { $0.folder == folder ? $0 : nil } ?? judge(folder)
        last = known
        return known.isWhole || !known.names.isEmpty && known.names.contains(path[path.utf8.index(after: slash)...].lowercased())
    }
    private func judge(_ folder: Substring) -> (folder: Substring, isWhole: Bool, names: Set<String>) {
        let key = Self.key(folder.isEmpty ? "/" : String(folder))
        func isIn(_ outer: String) -> Bool { FilePlaces.contains(key, in: outer) }
        return (folder, Self.parents.contains(key) || Self.system.contains(where: isIn) && !Self.open.contains(where: isIn), places[key] ?? [])
    }
    /// 数据卷有两种写法，换成平常那种。
    private static func key(_ path: String) -> String {
        let data = "/system/volumes/data", path = path.lowercased()
        return path == data ? "/" : path.hasPrefix(data + "/") ? String(path.dropFirst(data.count)) : path
    }
}
