import AppKit
import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing
import ToolkitTestSupport

/// 规格第 4 节「文件与文件夹」。文件都是真的，只在自己建的临时目录里；别的应用、剪贴板、废纸篓都是替身。
@MainActor @Suite final class 文件的动作 {
    private let bench = FilesBench(), root: String
    private var work: FakeFileWork { bench.fakes.fileWork }
    init() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SearchActions-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let real = try #require(realpath(folder.path, nil)); defer { free(real) }
        root = String(cString: real)
        bench.bench.capabilities.register(.fileDisk) { _ in SystemFileDisk() }
        bench.settings.roots = [RootRecord(id: bench.workID, title: "工作", path: root, volume: "v", relative: "w")]
        bench.index.roots = [RootStatus(id: bench.workID, title: "工作", path: root, display: .current)]
    }
    isolated deinit { try? FileManager.default.removeItem(atPath: root) }

    @discardableResult private func write(_ path: String, _ text: String = "内容") throws -> String {
        let url = URL(filePath: root + "/" + path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url.path
    }
    @discardableResult private func make(_ path: String) throws -> String { try FileManager.default.createDirectory(atPath: root + "/" + path, withIntermediateDirectories: true); return root + "/" + path }
    private func text(_ path: String) -> String? { try? String(contentsOfFile: path.hasPrefix("/") ? path : root + "/" + path, encoding: .utf8) }
    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path.hasPrefix("/") ? path : root + "/" + path) }
    /// 照全名找到这一行。
    private func row(_ path: String, kind: FileHit.Kind = .file) async throws -> SearchResult {
        bench.spotlight.set { $0.names = [[file(path, kind: kind)]] }
        return try #require(try await bench.search("\"\((path as NSString).lastPathComponent)\"").items.first { $0.id == path })
    }
    private func action(_ id: String, _ row: SearchResult) throws -> SearchResult.Action { try #require(row.actions.first { $0.id == id }, "\(id)") }
    private func change(_ id: String, _ row: SearchResult) async throws -> SearchOutcome {
        guard case .change(let body) = try action(id, row).effect else { throw ActionError.notAccepted }
        return try await body()
    }
    private func submenu(_ row: SearchResult) async throws -> [SearchResult.Action] {
        guard case .submenu(let load) = try action("openWith", row).effect else { throw ActionError.notAccepted }
        return try await load()
    }
    private func run(_ action: SearchResult.Action) async throws { guard case .run(let body) = action.effect else { throw ActionError.notAccepted }; try await body() }
    private func edit(_ row: SearchResult) throws -> SearchEdit { guard case .edit(let edit) = try action("rename", row).effect else { throw ActionError.notAccepted }; return edit }
    private func component() async throws -> FilesComponent { try await bench.component() }
    private func reason(_ body: () async throws -> Void) async -> String? {
        do { try await body(); return nil } catch { if case .failed(_, let text)? = error as? ActionError { return text }; return "\(error)" }
    }

    // MARK: 列哪些

    private static let titles = ["打开", "预览", "打开方式", "在访达中显示", "看所在的文件夹", "固定", "在终端打开", "显示简介", "复制文件", "复制路径", "复制名称", "分享…", "改名…", "移动到…", "复制到…", "移到废纸篓"]
    @Test func 文件的次序_分组与按键照画板_没试过的两项先不列() async throws {
        let path = try write("报价.pdf"), plain = try await row(path).actions
        #expect(plain.map(\.title) == Self.titles.filter { $0 != "显示简介" && $0 != "分享…" })
        #expect(!FileActions.hasTriedInfo && !FileActions.hasTriedShare)
        let files = try await component().files; files.listsInfo = true; files.listsShare = true
        let actions = try await row(path).actions
        #expect(actions.map(\.title) == Self.titles && actions.filter(\.startsGroup).map(\.title) == ["复制文件", "改名…"])
        let command: KeyCombo.Modifiers = .command
        let keys: [KeyCombo?] = [nil, KeyCombo(49), KeyCombo(31, command), KeyCombo(36, command), KeyCombo(126, command), nil, KeyCombo(17, [.option, .command]), KeyCombo(34, command), KeyCombo(8, command), KeyCombo(8, [.option, .command]), nil, nil, nil, nil, nil, KeyCombo(51, command)]
        #expect(actions.map(\.key) == keys)
        #expect(actions.filter(\.needsLayer).map(\.title) == ["移到废纸篓"] && actions.filter(\.opensWindow).map(\.title) == ["分享…", "移动到…", "复制到…"] && actions.allSatisfy { $0.confirmation == nil && !$0.isDestructive })
        let symbols = actions.map(\.symbol) + ["a.square", "chevron.right", "plus", "ellipsis", "app"]
        #expect(symbols.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil } == [])
        #expect(Set(actions.map(\.id)).count == actions.count)
    }
    /// 底栏「正在…」照抄这一句，没给的只写「正在处理」。
    @Test func 会改磁盘的都给了正在做什么的整句_别的不给() async throws {
        let files = try await component().files, hit = FileHit(path: root + "/报价", kind: .folder, level: 0, inode: 9, device: 2)
        let actions = files.list(hit, at: files.site(roots: []), add: { SearchOutcome(text: "") })
        #expect(actions.filter { $0.progressTitle != nil }.map { [$0.id, $0.progressTitle!] } == [["addFolder", "正在添加到搜索目录"], ["rename", "正在改名"], ["move", "正在移动"], ["copy", "正在复制"], ["trash", "正在移到废纸篓"]])
        for action in actions {
            let isShown = switch action.effect { case .change, .edit: true; case .run, .rewrite, .submenu: false }
            #expect(isShown == (action.progressTitle != nil), "\(action.id)")
        }
    }
    @Test func 只打开一个常量_只多那一项() async throws {
        let path = try write("报价.pdf"), files = try await component().files
        files.listsInfo = true; #expect(try await row(path).actions.map(\.title) == Self.titles.filter { $0 != "分享…" })
        files.listsInfo = false; files.listsShare = true; #expect(try await row(path).actions.map(\.title) == Self.titles.filter { $0 != "显示简介" })
    }
    @Test func 文件夹多一项进入_键是Cmd下_只留筛选() async throws {
        let path = try make("报价"), item = try await row(path, kind: .folder)
        #expect(Array(item.actions.map(\.title).prefix(3)) == ["打开", "进入", "预览"] && item.actions[1].key == KeyCombo(125, .command))
        let next = try #require(bench.rewrite(item.actions[1])), place = try #require(item.enter)
        #expect(next.text == "" && next.tokens.count == 1 && next.tokens[0].isSamePlace(as: place) && next.tokens[0].trail != nil)
        bench.spotlight.set { $0.names = [[SpotlightFile(path: path, kind: .folder, modified: .now, size: nil)]] }
        let filtered = try #require(try await bench.search("报价 -草稿 改于:今年 ").items.first { $0.id == path })
        let kept = try #require(bench.rewrite(filtered.actions.first { $0.id == "enter" }))
        #expect(kept.text == "" && kept.tokens.map(\.isFilter) == [false, true])
        // 看起来是一个文件的文件夹没有。
        #expect(try await !row(make("报价.rtfd"), kind: .folder).actions.contains { $0.id == "enter" })
    }
    @Test func 没有文件戳的不列改磁盘的几项_宿主没有这项能力时一项都不多() async throws {
        let bench = FilesBench(), path = FilesBench.home + "/报价.pdf"
        bench.spotlight.set { $0.names = [[file(path)]] }; bench.disk.put(path)
        #expect(try await bench.search("报价").items[0].actions.map(\.id) == ["open", "preview", "openWith", "reveal", "container", "pin", "terminal", "copyFile", "copyPath", "copyName"])
        bench.disk.put(path, .found(FileFacts(kind: .file, inode: 7)))   // 两个号缺一个也不行
        #expect(try await !bench.search("报价").items[0].actions.contains { $0.id == "trash" })
        let hit = FileHit(path: path, kind: .file, level: 0, inode: 7, device: 1), bare = FileActions(ComponentContext(owner: Owner(component: "search.files", epoch: 0, ledger: Ledger())) { _ in nil }, DiskLane())
        #expect(bare.list(hit, at: bare.site(roots: [])).map(\.id) == ["open", "preview", "reveal", "copyFile", "copyPath", "copyName"])
    }

    // MARK: 不给动的位置

    private nonisolated static let home = URL.homeDirectory.path
    private nonisolated static let spots: [(String, String, Bool)] = [
        ("已添加的目录", "\(home)/Work/合同", true), ("它的上级", "\(home)/Work", true), ("大小写不同", "\(home)/work", true), ("它里面的", "\(home)/Work/合同/甲", false), ("名称开头一样的", "\(home)/Work/合同二", false),
        ("个人目录", home, true), ("桌面", "\(home)/Desktop", true), ("资源库", "\(home)/Library", true), ("资源库里的一个", "\(home)/Library/Preferences", true), ("用户的废纸篓", "\(home)/.Trash", true), ("桌面里的", "\(home)/Desktop/甲", false), ("自己建的", "\(home)/甲", false),
        ("云盘", "\(home)/Library/Mobile Documents", true), ("iCloud 云盘", "\(home)/Library/Mobile Documents/com~apple~CloudDocs", true), ("别家的云盘", "\(home)/Library/CloudStorage/Dropbox", true), ("云盘里的", "\(home)/Library/CloudStorage/Dropbox/甲", false),
        ("启动磁盘", "/", true), ("外接磁盘", "/Volumes/归档盘", true), ("外接磁盘里的", "/Volumes/归档盘/甲", false), ("挂在别处的磁盘", "/Users/Shared/挂载/盘", true), ("那块盘的上级", "/Users/Shared/挂载", true),
        ("系统", "/System/Library/Fonts", true), ("系统的资源库", "/Library/Fonts", true), ("应用程序", "/Applications", true), ("别人的个人目录", "/Users/别人", true), ("命令", "/usr/bin/true", true), ("设置文件", "/private/etc/hosts", true), ("换了写法的桌面", "/System/Volumes/Data\(home)/Desktop", true),
        ("应用程序里的文件", "/Applications/说明.txt", false),
    ]
    @Test(arguments: spots) func 这些位置不给改名移动与移到废纸篓_复制到照给(_ name: String, _ path: String, _ isFixed: Bool) async throws {
        let bench = FilesBench(), files = try await bench.component().files
        files.mounts = { [Mount(path: "/", device: 1, isReadOnly: true), Mount(path: "/Volumes/归档盘", device: 3, isReadOnly: false), Mount(path: "/Users/Shared/挂载/盘", device: 4, isReadOnly: false)] }
        let hit = FileHit(path: path, kind: .folder, level: 0, inode: 9, device: 2), ids = files.list(hit, at: files.site(roots: [FilesBench.contracts])).map(\.id)
        #expect(["rename", "move", "copy", "trash"].filter(ids.contains) == (isFixed ? ["copy"] : ["rename", "move", "copy", "trash"]), "\(name)")
    }
    /// 同一批结果共用一份，上一次问的文件夹记着，换来换去不能串。
    @Test func 不给动的位置_连着问与单独问一样() {
        func fresh() -> FixedPlaces { FixedPlaces(roots: [FilesBench.contracts], mounts: ["/", "/Volumes/归档盘", "/Users/Shared/挂载/盘"]) }
        let shared = fresh()
        for (name, path, isFixed) in Self.spots + Self.spots.reversed() { #expect(shared.contains(path) == isFixed && fresh().contains(path) == isFixed, "\(name)") }
        for name in ["甲", "Desktop", "乙", "LIBRARY"] { #expect(shared.contains("\(Self.home)/\(name)") == ["Desktop", "LIBRARY"].contains(name), "\(name)") }
    }
    @Test func 已添加的目录在面板里也不给_断开着的也算() async throws {
        let bench = FilesBench(); try bench.addRoots(.offline)
        let above = FilesBench.home + "/归档"
        bench.settings.roots.append(RootRecord(title: "旧", path: above + "/旧", volume: "x", relative: "旧"))
        bench.spotlight.set { $0.names = [[file(above, kind: .folder)]] }; bench.disk.put(above, .found(FileFacts(kind: .folder, device: 1, inode: 3)))
        #expect(try await bench.search("归档").items.first { $0.id == above }?.actions.map(\.id).suffix(2) == ["copyName", "copy"])
    }
    @Test func 只读的盘不给移动到_应用不在这里挪动() async throws {
        let files = try await component().files
        files.mounts = { [Mount(path: "/Volumes/光盘", device: 3, isReadOnly: true)] }
        let site = files.site(roots: [])
        func ids(_ hit: FileHit) -> [String] { files.list(hit, at: site).map(\.id).filter(["rename", "move", "copy", "trash"].contains) }
        #expect(ids(FileHit(path: "/Volumes/光盘/甲.txt", kind: .file, level: 0, inode: 1, device: 3)) == ["rename", "copy", "trash"])
        #expect(ids(FileHit(path: "/Applications/甲.app", kind: .folder, level: 0, inode: 1, device: 2)) == ["copy"])
    }
    @Test func 系统记着的盘_设备号与看到的一致() throws {
        var info = stat(); #expect(lstat(root, &info) == 0)
        let mine = Mount.all().filter { $0.device == UInt64(UInt32(bitPattern: info.st_dev)) }
        #expect(mine.count == 1 && mine[0].isReadOnly == false && Mount.all().contains { $0.path == "/" })
    }

    // MARK: 打开方式、终端、简介、分享

    @Test func 打开方式展开时才查_默认的在前带图标_末尾选其他应用() async throws {
        let path = try write("报价.pdf"), url = URL(filePath: path), apps = ["/应用/阅卷.app", "/应用/纸上谈.app"].map { URL(filePath: $0) }
        var asked = 0
        work.applications = { _ in asked += 1; return apps }
        let item = try await row(path); #expect(asked == 0)
        let menu = try await submenu(item)
        let icons: [SearchResult.Icon?] = [.file(apps[0]), .file(apps[1]), nil]
        #expect(asked == 1 && menu.map(\.title) == ["阅卷", "纸上谈", "选其他应用…"] && menu.map(\.icon) == icons)
        #expect(menu.map(\.startsGroup) == [false, false, true] && menu.map(\.opensWindow) == [false, false, true])
        try await run(menu[1]); #expect(work.events == [.open(url, with: apps[1])])
        // 取消就只是取消。
        await #expect(throws: ActionError.cancelled) { try await self.run(menu[2]) }
        #expect(work.events.count == 1)
        bench.fakes.files.onPick = { request in if case .application = request.kind { URL(filePath: "/应用/览胜.app") } else { nil } }
        try await run(menu[2]); #expect(work.events.last == .open(url, with: URL(filePath: "/应用/览胜.app")))
        work.applications = { _ in [] }; #expect(try await submenu(item).map(\.title) == ["选其他应用…"])
    }
    @Test func 在终端打开_文件用所在的文件夹_设置里换得了_不在了就用系统的() async throws {
        let path = try write("合同/报价.pdf"), folder = URL(filePath: root + "/合同"), chosen = try make("别的终端.app")
        func target(_ url: URL, _ app: String?) -> Bool { if case .terminal(let at, let with)? = work.events.last { at.path == url.path && with?.path == app } else { false } }
        try await run(action("terminal", row(path))); #expect(target(folder, nil))
        try await run(action("terminal", row(folder.path, kind: .folder))); #expect(target(folder, nil) && work.events.count == 2)
        bench.settings.terminal = URL(filePath: chosen)
        try await run(action("terminal", row(path))); #expect(target(folder, chosen))
        try FileManager.default.removeItem(atPath: chosen)
        try await run(action("terminal", row(path))); #expect(target(folder, nil))
        // 看起来是一个文件的文件夹，用它所在的。
        try await run(action("terminal", row(make("合同/a.rtfd"), kind: .folder))); #expect(target(folder, nil) && work.events.count == 5)
    }
    @Test func 显示简介与分享_打开常量后走得通() async throws {
        let path = try write("报价.pdf"), url = URL(filePath: path), files = try await component().files
        files.listsInfo = true; files.listsShare = true
        let item = try await row(path)
        try await run(action("info", item)); try await run(action("share", item))
        #expect(work.events == [.info(url), .share(url)])
        work.error = .failed(.file, "没有打开简介"); #expect(await reason { try await self.run(self.action("info", item)) } == "没有打开简介")
    }

    // MARK: 复制到剪贴板

    @Test func 复制文件给的是文件本身_路径与名称是文字() async throws {
        let path = try write("报价.pdf"), item = try await row(path)
        try await run(action("copyFile", item))
        #expect(bench.text.files.map(\.url) == [URL(filePath: path)] && bench.text.files[0].grant == .searchResult && bench.text.written.isEmpty)
        try await run(action("copyPath", item)); try await run(action("copyName", item))
        #expect(bench.text.written == [path, "报价.pdf"])
    }

    // MARK: 改名

    @Test func 改名先选中后缀前的部分_文件夹与没有后缀的全选() async throws {
        for (name, isFolder, selected) in [("报价.pdf", false, "报价"), ("a.tar.gz", false, "a.tar"), ("说明", false, "说明"), (".zshrc", false, ".zshrc"), ("v1.2", true, "v1.2"), ("报价.rtfd", true, "报价")] {
            let path = isFolder ? try make(name) : try write(name)
            let hit = FileHit(path: path, kind: isFolder ? .folder : .file, level: 0, inode: 1, device: 1), files = try await component().files
            guard case .edit(let edit)? = files.list(hit, at: files.site(roots: [])).first(where: { $0.id == "rename" })?.effect else { Issue.record("没有改名"); continue }
            #expect(edit.text == name && String(name[edit.selection]) == selected)
        }
    }
    @Test func 新名称当场校验_换了后缀才问() async throws {
        let path = try write("报价.pdf"); try write("合同.pdf"); try write("旧报价.PDF")
        let edit = try edit(await row(path))
        for (name, problem) in [("", "名称不能是空的"), ("  ", "名称不能是空的"), ("a/b.pdf", "名称里不能有 / 和 :"), ("a:b.pdf", "名称里不能有 / 和 :"), ("..", "名称不能用"), (String(repeating: "长", count: 252) + ".pdf", "名称太长"), (String(repeating: "😀", count: 126) + ".pdf", "名称太长"), ("合同.pdf", "已有同名文件"),
                                (String(repeating: "长", count: 251) + ".pdf", nil), (String(repeating: "😀", count: 125) + ".pdf", nil), ("报价二.pdf", nil), ("报价.PDF", nil)] as [(String, String?)] {
            #expect(await edit.validate(name) == problem, "\(name)")
        }
        for (name, question) in [("报价.txt", "后缀从 .pdf 改成 .txt？"), ("报价", "要去掉后缀 .pdf？"), ("报价二.PDF", nil), ("报价二.pdf", nil)] as [(String, String?)] { #expect(edit.confirm(name) == question, "\(name)") }
        let bare = try self.edit(await row(write("说明"))), folder = try self.edit(await row(make("v1.2"), kind: .folder))
        #expect(bare.confirm("说明.md") == "要加上后缀 .md？" && folder.confirm("v1.3") == nil)
    }
    @Test func 两百个汉字的名称改得成() async throws {
        let path = try write("报价.pdf", "甲"), name = String(repeating: "长", count: 200) + ".pdf", edit = try edit(await row(path))
        #expect(await edit.validate(name) == nil); _ = try await edit.commit(name)
        #expect(text(name) == "甲" && !exists(path))
    }
    /// 同一个文件的另一个名称也是名称，不能当成「只改大小写」放过去。
    @Test func 硬链接的另一个名称算同名() async throws {
        let path = try write("报价.pdf"); #expect(link(path, root + "/副本.pdf") == 0)
        #expect(try await edit(row(path)).validate("副本.pdf") == "已有同名文件")
    }
    @Test func 改名后写结果_撤销改回来_只改大小写也行() async throws {
        let path = try write("Report.pdf", "甲"), edit = try edit(await row(path)), done = try await edit.commit("report.pdf")
        func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: root) }
        #expect(done.text == "已改名" && !done.keepsRow); #expect(try names() == ["report.pdf"])
        try await done.undo?(); #expect(try names() == ["Report.pdf"]); #expect(text("Report.pdf") == "甲")
        let again = try await edit.commit("新.pdf"); try write("Report.pdf", "别人的")
        #expect(await reason { try await again.undo?() } == "改不回去，它现在叫「新.pdf」" && text("Report.pdf") == "别人的" && text("新.pdf") == "甲")
        try FileManager.default.removeItem(atPath: root + "/新.pdf")
        #expect(await reason { try await again.undo?() } == "改不回去，它已经不在原处了")
    }

    // MARK: 移动、复制、移到废纸篓

    @Test func 移动到选好的文件夹_撤销放回去_放不回去说明在哪() async throws {
        let path = try write("报价.pdf", "甲"), folder = try make("归档"), item = try await row(path)
        bench.fakes.files.onPick = { request in if case .folder = request.kind { URL(filePath: folder) } else { nil } }
        let done = try await change("move", item)
        #expect(done.text == "已移动到「归档」" && !done.keepsRow && !exists(path) && text("归档/报价.pdf") == "甲")
        try await done.undo?(); #expect(text(path) == "甲" && !exists("归档/报价.pdf"))
        let again = try await change("move", row(path)); try write("报价.pdf", "别人的")
        #expect(await reason { try await again.undo?() } == "放不回去，它还在「归档」" && text(path) == "别人的" && text("归档/报价.pdf") == "甲")
        try FileManager.default.removeItem(atPath: root + "/归档/报价.pdf"); try write("归档/报价.pdf", "又一个")
        #expect(await reason { try await again.undo?() } == "放不回去，它已经不在「归档」了" && text("归档/报价.pdf") == "又一个")
    }
    @Test func 原件没能移走_两份都在_那一行还能用_撤销收掉多出来的() async throws {
        let path = try write("报价.pdf", "甲"), folder = try make("归档盘"), item = try await row(path)
        bench.fakes.files.onPick = { _ in URL(filePath: folder) }; work.keepsOriginal = true
        let done = try await change("move", item)
        #expect(done.text == "已复制到「归档盘」，原件没能移走" && done.keepsRow && text(path) == "甲" && text("归档盘/报价.pdf") == "甲")
        try await done.undo?(); #expect(text(path) == "甲" && !exists("归档盘/报价.pdf"))
        // 撤销时回得来、那边却没移走。
        work.keepsOriginal = false; let moved = try await change("move", row(path)); work.keepsOriginal = true
        #expect(await reason { try await moved.undo?() } == "已放回原处，「归档盘」里还留着一份" && text(path) == "甲")
    }
    @Test func 复制到_原来那一行还能用_撤销把副本移到废纸篓() async throws {
        let path = try write("报价.pdf", "甲"), folder = try make("归档"), item = try await row(path)
        bench.fakes.files.onPick = { _ in URL(filePath: folder) }
        let done = try await change("copy", item)
        #expect(done.text == "已复制到「归档」" && done.keepsRow && text(path) == "甲" && text("归档/报价.pdf") == "甲")
        #expect(await reason { _ = try await self.change("copy", item) } == "「归档」里已有同名文件")
        work.error = .failed(.file, "这个磁盘没有废纸篓"); #expect(await reason { try await done.undo?() } == "撤不掉，副本还在「归档」")
        work.error = nil; try await done.undo?()
        #expect(work.events.last == .trash(URL(filePath: folder + "/报价.pdf")) && !exists("归档/报价.pdf") && text(path) == "甲")
        #expect(await reason { try await done.undo?() } == "副本已经不在「归档」了")
        // 文件夹不能放进它自己里面。
        let inner = try make("归档/里面"); bench.fakes.files.onPick = { _ in URL(filePath: inner) }
        for id in ["move", "copy"] { #expect(await reason { _ = try await self.change(id, self.row(folder, kind: .folder)) } == "不能放进它自己里面") }
    }
    @Test func 移到废纸篓不问_撤销放回去_放不回去说明还在不在() async throws {
        let path = try write("报价.pdf", "甲"), done = try await change("trash", row(path))
        #expect(done.text == "已移到废纸篓" && !done.keepsRow && !exists(path) && work.events == [.trash(URL(filePath: path))])
        try await done.undo?(); #expect(text(path) == "甲")
        let again = try await change("trash", row(path)); try write("报价.pdf", "别人的")
        #expect(await reason { try await again.undo?() } == "放不回去，它还在废纸篓" && text(path) == "别人的")
        try FileManager.default.removeItem(at: work.trashFolder)
        #expect(await reason { try await again.undo?() } == "放不回去，它已经不在废纸篓了")
    }
    /// 撤销后面板马上重查，索引与系统搜索这时只知道它没了，还不知道它回来了。
    @Test(arguments: ["trash", "rename", "move"]) func 撤销后几路都还当它不在_重查照样有它_接着能用(_ id: String) async throws {
        let path = try write("工作/报价.pdf", "付款"), folder = try make("归档"), session = UUID()
        bench.settings.searchesContent = true; bench.fakes.files.onPick = { _ in URL(filePath: folder) }
        func found(_ text: String) async throws -> [SearchResult] { let answer = try await bench.search(text, session: session); #expect(answer.isDone); return answer.items }
        // 靠名称、只写条件、只有正文对得上。
        for (text, isInText) in [("报价", false), ("ext:pdf ", false), ("付款", true)] {
            bench.spotlight.set { $0.names = isInText ? [] : [[file(path)]]; $0.contents = isInText ? [[file(path)]] : [] }
            let row = try #require(try await found(text).first), done = id == "rename" ? try await edit(row).commit("合同.md") : try await change(id, row)
            bench.spotlight.set { $0.names = []; $0.contents = [] }
            try await done.undo?()
            let again = try await found(text); #expect(again.map(\.id) == [path], "\(text)")
            #expect(await again.first?.verify?() == nil)
            let twice = try await change("trash", try #require(again.first)); #expect(try await found(text).isEmpty)   // 真没了的不列
            try await twice.undo?()
        }
        #expect(try await found("报价").count == 1); #expect(try await found("合同").isEmpty)
        try await component().searchEnded(session); #expect(try await found("报价").isEmpty)   // 收起面板就不再替它们说
    }
    /// 面板只留选中的那一行，别的不在答复里就从列表里撤掉了。
    @Test(arguments: ["trash", "rename", "move"]) func 撤销的是文件夹_原来列着的_在它里面的也都还在(_ id: String) async throws {
        let folder = try make("报价"), inner = try write("报价/2026/报价单.pdf"), byText = try write("报价/合同.md", "报价"), gone = try write("报价/报价旧.md"), other = try write("报价表.pdf"), target = try make("归档")
        bench.settings.searchesContent = true; bench.fakes.files.onPick = { _ in URL(filePath: target) }
        bench.spotlight.set { $0.names = [[file(folder, kind: .folder), file(inner), file(gone), file(other)]]; $0.contents = [[file(byText)]] }
        let rows = try await bench.search("报价").items, row = try #require(rows.first { $0.id == folder }); #expect(Set(rows.map(\.id)) == [folder, inner, byText, gone, other])
        let done = id == "rename" ? try await edit(row).commit("改过") : try await change(id, row)
        bench.spotlight.set { $0.names = [[file(other)]]; $0.contents = [] }
        try await done.undo?(); try FileManager.default.removeItem(atPath: gone)
        for _ in 0..<2 {
            let again = try await bench.search("报价"); #expect(again.isDone && Set(again.items.map(\.id)) == [folder, inner, byText, other])   // 真没了的不列
            for item in again.items { #expect(await item.verify?() == nil) }
        }
    }
    @Test func 撤销后磁盘答得慢_没看到之前不说没有() async throws {
        let path = try write("报价.pdf"), done = try await change("trash", row(path)); try await done.undo?()
        bench.spotlight.set { $0.names = [] }; bench.bench.capabilities.register(.fileDisk) { _ in SlowDisk(path) }
        let answer = try await bench.search("报价")
        #expect(answer.items.map(\.id) == [path] && !answer.batches.contains { $0.isFinal && $0.items.isEmpty })
    }
    @Test func 取消选文件夹_取消复制_都只是取消_什么也不留() async throws {
        let path = try write("报价.pdf", "甲"), folder = try make("归档"), item = try await row(path)
        for id in ["move", "copy"] { await #expect(throws: ActionError.cancelled) { _ = try await self.change(id, item) } }
        #expect(work.events.isEmpty)
        bench.fakes.files.onPick = { _ in URL(filePath: folder) }; let gate = Gate(); work.working = gate
        for id in ["move", "copy"] {
            let going = Task { try await self.change(id, item) }
            #expect(await eventually { gate.arrivals > 0 }); going.cancel()
            await #expect(throws: ActionError.cancelled) { _ = try await going.value }
        }
        #expect(text(path) == "甲"); #expect(try FileManager.default.contentsOfDirectory(atPath: folder).isEmpty)
    }
    @Test(arguments: ["rename", "move", "copy", "trash"]) func 同名位置换成了另一个_不去动它(_ id: String) async throws {
        let path = try write("报价.pdf", "甲"), folder = try make("归档"), item = try await row(path)
        bench.fakes.files.onPick = { _ in URL(filePath: folder) }
        try FileManager.default.moveItem(atPath: path, toPath: root + "/搬走.pdf"); try write("报价.pdf", "别人的")
        #expect(await item.verify?() == "文件不在原处了")   // 面板在这里就停了
        #expect(await reason { if id == "rename" { _ = try await self.edit(item).commit("新.pdf") } else { _ = try await self.change(id, item) } } == "「报价.pdf」已经不是原来那个了")
        #expect(text(path) == "别人的" && text("搬走.pdf") == "甲" && !exists("新.pdf") && !exists("归档/报价.pdf") && work.events.isEmpty)
    }
    @Test func 关掉文件搜索以后_留着的动作不再起作用() async throws {
        let path = try write("报价.pdf", "甲"), done = try await change("trash", row(write("合同.pdf"))), item = try await row(path)
        try await bench.bench.runtime.disable(["search.files"])
        await #expect(throws: ActionError.self) { try await done.undo?() }   // 不能当成已经撤销
        for id in ["open", "copyFile", "terminal"] { await #expect(throws: ActionError.self) { try await self.run(self.action(id, item)) } }
        await #expect(throws: ActionError.self) { _ = try await self.change("trash", item) }
        #expect(text(path) == "甲" && work.events.count == 1 && bench.text.files.isEmpty)
    }

    // MARK: 链接

    /// 「实际」里有一份报价，「链接夹」指向它。
    private func symlink(_ name: String = "链接夹", to target: String = "实际") throws -> String {
        try write("实际/报价.md", "甲")
        try FileManager.default.createSymbolicLink(atPath: root + "/" + name, withDestinationPath: root + "/" + target)
        return root + "/" + name
    }
    private func target(_ path: String) -> String? { try? FileManager.default.destinationOfSymbolicLink(atPath: path) }
    @Test func 指向文件夹的链接多一项进入_终端开在里面_指向应用的不在这里挪动_断掉的照文件() async throws {
        let path = try symlink(), item = try await row(path, kind: .link), place = try #require(item.enter)
        #expect(item.category == .folders && Array(item.actions.map(\.title).prefix(3)) == ["打开", "进入", "预览"] && item.actions[1].key == KeyCombo(125, .command))
        #expect(bench.rewrite(item.actions[1])?.tokens.first?.isSamePlace(as: place) == true)
        try await run(action("terminal", item)); #expect(work.events == [.terminal(URL(filePath: path), with: nil)])
        let broken = try await row(symlink("断", to: "没有"), kind: .link)
        #expect(broken.category == .files && broken.enter == nil && !broken.actions.contains { $0.id == "enter" } && broken.actions.contains { $0.id == "trash" })
        try make("助手.app"); _ = try symlink("用.app", to: "助手.app")
        let app = try #require(try await bench.search("\(root)/用").items.first { $0.title == "用.app" })
        #expect(app.category == .apps && app.enter == nil && app.actions.map(\.id).filter(["enter", "rename", "move", "copy", "trash"].contains) == ["copy"])
        // 浏览时列出的也一样。
        let here = try #require(try await bench.search("\(root)/").items.first { $0.id == path })
        #expect(here.actions.map(\.id) == item.actions.map(\.id).filter { $0 != "container" } && bench.rewrite(here.actions[1])?.tokens.first?.isSamePlace(as: place) == true)
    }
    /// 链接与它指着的文件夹是两样东西：动的只能是链接。
    @Test(arguments: [false, true]) func 改名移动复制与移到废纸篓_动的是链接自己_指着的文件夹不动(_ isBrowsing: Bool) async throws {
        let path = try symlink(), real = root + "/实际", folder = try make("归档"), before = FakeFileWork.stamp(URL(filePath: real))
        bench.fakes.files.onPick = { _ in URL(filePath: folder) }
        func item() async throws -> SearchResult { try await isBrowsing ? #require(bench.search("\(root)/").items.first { $0.id == path }) : row(path, kind: .link) }
        func isWhole() -> Bool { FakeFileWork.stamp(URL(filePath: real)) == before && text("实际/报价.md") == "甲" }
        // 看起来是文件夹，改名时点后面的也不当后缀。
        let edit = try edit(await item()); #expect(edit.confirm("链.二") == nil)
        let renamed = try await edit.commit("链.二"); #expect(target(root + "/链.二") == real && target(path) == nil && isWhole())
        try await renamed.undo?(); #expect(target(path) == real && isWhole())
        let moved = try await change("move", item()); #expect(target(folder + "/链接夹") == real && target(path) == nil && isWhole())
        try await moved.undo?(); #expect(target(path) == real && target(folder + "/链接夹") == nil && isWhole())
        let copied = try await change("copy", item()); #expect(target(folder + "/链接夹") == real && target(path) == real && isWhole())
        try await copied.undo?(); #expect(target(folder + "/链接夹") == nil && target(path) == real && isWhole())
        let trashed = try await change("trash", item()); #expect(target(path) == nil && !exists(path) && isWhole())
        try await trashed.undo?(); #expect(target(path) == real && isWhole())
        // 原处换成了真的文件夹，里面的东西不能跟着没了。
        let old = try await item()
        try FileManager.default.removeItem(atPath: path); try write("链接夹/别人的.md", "乙")
        #expect(await old.verify?() == "文件不在原处了")
        #expect(await reason { _ = try await self.change("trash", old) } == "「链接夹」已经不是原来那个了" && text("链接夹/别人的.md") == "乙")
    }

    // MARK: 添加到搜索目录

    @Test func 浏览时被内置规则略过的能添加_自己加的规则挡住的不给() async throws {
        try write("项目/Cargo.toml", ""); try write("项目/target/a.txt"); try make("项目/普通"); try make("项目/我的")
        bench.settings.excludes.append(.name("我的"))
        let answer = try await bench.search("\(root)/项目/")
        func ids(_ name: String) -> [String] { answer.items.first { $0.title == name }?.actions.map(\.id) ?? [] }
        #expect(ids("target").contains("addFolder") && !ids("普通").contains("addFolder") && !ids("我的").contains("addFolder") && !ids("我的").isEmpty)
        let item = try #require(answer.items.first { $0.title == "target" }), titles = item.actions.map(\.title)
        #expect(titles.firstIndex(of: "添加到搜索目录") == titles.firstIndex(of: "复制文件")! - 1 && item.accessories.contains(.tag("不查找")))
        let done = try await change("addFolder", item), path = root + "/项目/target"
        #expect(done.text == "已添加到搜索目录" && done.keepsRow && bench.settings.roots.map(\.path) == [root, path] && bench.index.applied.last?.roots.count == 2)
        #expect(!ids("target").contains("addFolder") && answer.items.first { $0.title == "target" }?.accessories.contains(.tag("不查找")) == false)
        #expect(!ids("target").contains("trash"))   // 现在它是已添加的目录了
        try await done.undo?(); #expect(bench.settings.roots.map(\.path) == [root])
    }
    @Test func 列出来的略过的也能添加_没有独立索引时不列() async throws {
        let path = try make("项目/build")
        bench.index.skippedHits = [FileHit(path: path, kind: .folder, level: 0, root: bench.workID, inode: 1)]
        bench.spotlight.set { $0.names = [] }
        let answer = try await bench.search("build")
        try await run(try #require(answer.last?.notices.first { $0.id == "skipped" }?.button))
        let item = try #require(answer.items.first { $0.id == path }), queries = bench.index.queries.count
        #expect(item.actions.contains { $0.id == "addFolder" })
        _ = try await change("addFolder", item)
        #expect(bench.settings.roots.map(\.path) == [root, path] && bench.index.queries.count == queries + 1)   // 当场再问一次，之后边扫边出
        let bare = FilesBench(hasIndex: false), files = try await bare.component().files
        #expect(!files.list(FileHit(path: path, kind: .folder, level: 0), at: files.site(roots: [])).contains { $0.id == "addFolder" })
    }
    /// 用户自己写进「不查找」的，添加了也还是找不到。
    @Test func 不查找的列出来以后_能进入_不给添加到搜索目录() async throws {
        let path = try make("项目/node_modules")
        bench.spotlight.set { $0.names = [[file(path, kind: .folder)]] }
        let answer = try await bench.search("node_modules")
        try await run(try #require(answer.last?.notices.first { $0.id == "skipped" }?.button))
        let ids = try #require(answer.items.first { $0.id == path }).actions.map(\.id)
        #expect(ids.contains("enter") && ids.contains("trash") && !ids.contains("addFolder"))
    }
    @Test func 终端应用是后加的可选字段_旧偏好照读() throws {
        var settings = FilesSettings(); settings.searchesContent = true
        let old = try JSONEncoder().encode(settings); #expect(!String(decoding: old, as: UTF8.self).contains("terminal"))
        #expect(try JSONDecoder().decode(FilesSettings.self, from: old) == settings && settings.terminal == nil)
        settings.terminal = URL(filePath: "/应用/甲.app"); #expect(try JSONDecoder().decode(FilesSettings.self, from: JSONEncoder().encode(settings)).terminal?.path == "/应用/甲.app")
    }
}

/// 看 `slow` 要等一会儿的磁盘。
private struct SlowDisk: FileDisk {
    let slow: String, disk = SystemFileDisk()
    init(_ slow: String) { self.slow = slow }
    func look(_ path: String) -> FileLook { if path == slow { Thread.sleep(forTimeInterval: 0.3) }; return disk.look(path) }
    func head(_ path: String, _ count: Int) -> Data? { disk.head(path, count) }
    func list(_ folder: String, limit: Int) -> FolderLook { disk.list(folder, limit: limit) }
    func volumes() -> [String] { [] }
    func leadsToFolder(_ path: String) -> Bool { disk.leadsToFolder(path) }
    func names(in folder: String) -> [String]? { disk.names(in: folder) }
    func spot(of path: String) -> VolumeSpot? { disk.spot(of: path) }
    func path(of spot: VolumeSpot) -> String? { disk.path(of: spot) }
}
