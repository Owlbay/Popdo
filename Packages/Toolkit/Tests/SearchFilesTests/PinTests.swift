import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing
import ToolkitTestSupport

/// 规格 search-extras 第 2 节「固定」。
@MainActor @Suite struct 固定的文件与文件夹 {
    private let bench = FilesBench()
    private static let work = FilesBench.work, price = work + "/报价.md", folder = work + "/客户", far = "/Volumes/归档盘/合同"
    init() throws {
        try bench.addRoots(); bench.disk.folder(FilesBench.home); bench.disk.folder(Self.work); bench.disk.folder(Self.folder); put(Self.price, 3)
        bench.disk.plug("盘", at: "/Volumes/归档盘")
    }
    private func put(_ path: String, _ inode: UInt64, kind: FileHit.Kind = .file) { bench.disk.put(path, .found(FileFacts(kind: kind, device: 1, inode: inode))) }
    private func pin(_ path: String, isFolder: Bool = false, volume: String = "boot", at time: Double = 0) {
        let relative = String(path.dropFirst(volume == "boot" ? 1 : "/Volumes/归档盘/".count))
        bench.settings.pins.append(PinnedFile(place: SavedPlace(VolumeSpot(volume: volume, relative: relative), path: path), isFolder: isFolder, pinnedAt: Date(timeIntervalSince1970: time)))
    }
    private func blank() async throws -> FilesBench.Answer { try await bench.start("").followed() }
    private func action(_ id: String, _ row: SearchResult) throws -> SearchResult.Action { try #require(row.actions.first { $0.id == id }, "\(id)") }
    private func change(_ id: String, _ row: SearchResult) async throws -> SearchOutcome {
        guard case .change(let body) = try action(id, row).effect else { throw ActionError.notAccepted }
        return try await body()
    }

    // MARK: 刚打开时

    @Test func 照存下的写_当场答完_盘与系统搜索都没碰过() async throws {
        pin(Self.folder, isFolder: true, at: 1); pin(Self.price, at: 2); pin(Self.far, isFolder: true, volume: "盘", at: 3); pin(FilesBench.home + "/Documents", isFolder: true, at: 4)
        let answer = try await bench.start("")
        #expect(answer.batches.count == 1 && answer.isDone && answer.titles == ["客户", "报价.md", "合同", "文稿"])
        #expect(answer.items.map(\.subtitle) == ["工作目录", "工作目录", "归档盘", "个人"] && answer.items.map(\.pinnedAt) == [1, 2, 3, 4].map { Date(timeIntervalSince1970: $0) })
        #expect(answer.items.map(\.icon) == [.symbol("folder"), .symbol("doc"), .symbol("folder"), .symbol("folder")] && answer.items.map { $0.enter != nil } == [true, false, true, true])
        #expect(answer.items.allSatisfy { $0.accessories.isEmpty && $0.preview == nil && $0.actions.contains { $0.id == "unpin" } && $0.actions.contains { $0.id == "container" && $0.key != nil } && $0.container != nil } && answer.items.map(\.category) == [.folders, .files, .folders, .folders])
        #expect(bench.disk.looked.isEmpty && bench.disk.opened.isEmpty && bench.disk.asked.isEmpty && bench.disk.listed.isEmpty && bench.spotlight.get { $0.probes.isEmpty } && bench.index.queries.isEmpty)
        // 外接盘上的没核对过，不给拖。
        #expect(answer.items.map { $0.dragFile != nil } == [true, true, false, true])
        #expect(try await bench.start("", only: .files).followed().items.isEmpty)   // 只在「全部」里
    }
    /// 整个面板的第一帧在应用测试里量；这里量固定满了时组件自己花多少。
    @Test func 固定满了也当场答完() async throws {
        await #expect(processExitsWith: .success) { do { try await 固定的文件与文件夹().answersAtOnce() } catch { Issue.record("\(error)") } }
    }
    @MainActor private func answersAtOnce() async throws {
        for index in 0..<FilesSettings.pinLimit { pin("\(Self.work)/报价\(index).md", at: Double(index)) }
        _ = try await blank()
        var best = Duration.seconds(9)
        for _ in 0..<5 { let cost = Cost(), answer = try await bench.start(""); best = min(best, cost.spent); #expect(answer.items.count == FilesSettings.pinLimit) }
        #expect(best < .milliseconds(16), "最快一次 \(best)")
    }
    @Test func 动作齐全_固定排在访达后面_打开也记一次() async throws {
        pin(Self.price)
        let row = try #require(try await blank().items.first), titles = row.actions.map(\.title)
        #expect(titles == ["打开", "预览", "打开方式", "在访达中显示", "看所在的文件夹", "取消固定", "在终端打开", "复制文件", "复制路径", "复制名称", "改名…", "移动到…", "复制到…", "移到废纸篓"])
        try await bench.act("open", on: row); #expect(bench.fakes.files.opened == [URL(filePath: Self.price)] && bench.settings.opens.ranks().recent.map(\.path) == [Self.price])
    }
    /// 与面板同序：排上动作，当场收起，动作才开始做。
    @Test func 面板收起以后动作照样做成() async throws {
        pin(Self.price)
        for id in ["open", "reveal", "terminal", "copyFile", "copyPath", "copyName"] {
            let session = UUID(), answer = try await bench.start("", session: session).followed(), row = try #require(answer.items.first)
            #expect(await row.verify?() == nil)
            guard case .run(let body) = try action(id, row).effect else { Issue.record("\(id)"); continue }
            let task = Task { () -> ActionError? in do throws(ActionError) { try await body(); return nil } catch { return error } }
            bench.bench.router.searchEnded(session)
            let failure = await task.value; #expect(failure == nil, "\(id)：\(String(describing: failure))")
        }
        #expect(bench.fakes.files.opened.map(\.path) == [Self.price] && bench.fakes.files.revealed == [[URL(filePath: Self.price)]])
        // 下次列出来又要重新核对。
        let row = try #require(try await blank().items.first)
        await #expect(throws: ActionError.stale) { guard case .run(let body) = try action("open", row).effect else { return }; try await body() }
    }
    @Test func 不在了写出来_仍能取消固定_换成了文件夹也算() async throws {
        pin(Self.price); pin(Self.folder, isFolder: true)
        let rows = try await blank().items
        bench.disk.put(Self.price, .missing); put(Self.folder, 9)
        for row in rows { #expect(await row.verify?() == "不在了") }
        guard case .run(let unpin) = try action("unpin", rows[0]).effect else { return #expect(Bool(false)) }
        try await unpin()
        #expect(bench.settings.pins.map(\.place.path) == [Self.folder])
    }
    @Test func 指向文件夹的链接固定后仍是文件夹() async throws {
        put(Self.folder, 9, kind: .link); bench.disk.lead(Self.folder); pin(Self.folder, isFolder: true)
        let row = try #require(try await blank().items.first); #expect(await row.verify?() == nil)
    }

    // MARK: 找回位置

    @Test func 盘换了挂载点仍打得开_新路径存回去_行还是那一行() async throws {
        pin(Self.far, isFolder: true, volume: "盘")
        let answer = try await blank(), row = try #require(answer.items.first), now = "/Volumes/归档盘 1/合同"
        bench.disk.plug("盘", at: "/Volumes/归档盘 1"); bench.disk.folder(now)
        bench.disk.plug("别的盘", at: "/Volumes/归档盘"); bench.disk.folder(Self.far)   // 同名的另一块不能顶替
        try await bench.act("open", on: row)
        #expect(bench.fakes.files.opened.map(\.path) == [now] && bench.settings.pins.map(\.place.path) == [now])
        let fresh = try #require(answer.items.first)
        #expect(fresh.id == row.id && fresh.quickLook?.path == now && fresh.dragFile?.path == now && fresh.enter?.value.hasSuffix(now) == true)
        // 「进入」用的还是旧路径时，读到不在了再找一次。
        bench.disk.plug("别的盘", at: nil); bench.disk.put(Self.far, .missing)
        bench.disk.plug("盘", at: "/Volumes/归档盘 2"); bench.disk.folder("/Volumes/归档盘 2/合同"); bench.disk.put("/Volumes/归档盘 2/合同/甲.txt"); bench.disk.open(now, .offline)
        let inside = try await bench.start("", [try #require(fresh.enter)]).followed()
        #expect(inside.titles == ["甲.txt"] && inside.last?.place?.value.hasSuffix("/Volumes/归档盘 2/合同") == true && bench.settings.pins.map(\.place.path) == ["/Volumes/归档盘 2/合同"])
    }
    @Test func 固定文件的盘换了挂载点_看所在的文件夹进到现在的位置() async throws {
        pin(Self.far + "/甲.txt", volume: "盘")
        let row = try #require(try await blank().items.first), now = "/Volumes/归档盘 1/合同"
        bench.disk.plug("盘", at: "/Volumes/归档盘 1"); bench.disk.folder(now); bench.disk.put(now + "/甲.txt"); bench.disk.open(Self.far, .offline)
        let inside = try await bench.follow(row.actions.first { $0.id == "container" })
        #expect(inside.titles == ["甲.txt"] && inside.last?.place?.value.hasSuffix(now) == true && bench.settings.pins.map(\.place.path) == [now + "/甲.txt"])
    }
    @Test func 盘没插写磁盘未连接_不去看它() async throws {
        pin(Self.far, isFolder: true, volume: "盘"); bench.disk.plug("盘", at: nil)
        let row = try #require(try await blank().items.first)
        #expect(await row.verify?() == "磁盘未连接" && bench.disk.looked.isEmpty)
    }
    @Test func 撤了权与断开的目录里的一个也不碰() async throws {
        pin(Self.price)
        for (display, reason) in [(RootStatus.Display.denied, "没有权限"), (.offline, "磁盘未连接")] {
            bench.index.roots[0].display = display
            let row = try #require(try await blank().items.first)
            #expect(await row.verify?() == reason && bench.disk.looked.isEmpty && bench.disk.asked.isEmpty)
        }
    }
    @Test func 没有独立索引时照样能固定() async throws {
        let bench = FilesBench(hasIndex: false)
        bench.disk.put(Self.price); bench.spotlight.set { $0.names = [[file(Self.price)]] }
        try await bench.act("pin", on: try #require(try await bench.search("报价").items.first))
        #expect(bench.settings.pins.map(\.place) == [SavedPlace(VolumeSpot(volume: "boot", relative: String(Self.price.dropFirst())), path: Self.price)])
        let row = try #require(try await bench.start("").followed().items.first); #expect(row.title == "报价.md")
        try await bench.act("open", on: row); #expect(bench.fakes.files.opened.map(\.path) == [Self.price])
    }

    // MARK: 固定与取消

    @Test func 查找时画图钉_当场换_取消了就没有() async throws {
        bench.spotlight.set { $0.names = [[file(Self.price)]] }
        let answer = try await bench.search("报价"), row = try #require(answer.items.first)
        #expect(row.pinnedAt == nil && row.actions.map(\.title).firstIndex(of: "固定") == 5 && row.actions.first { $0.id == "pin" }?.staysOpen == true)
        try await bench.act("pin", on: row)
        let pinned = try #require(answer.items.first)
        #expect(pinned.pinnedAt != nil && pinned.accessories.last == .symbol("pin.fill", name: "已固定") && pinned.actions.contains { $0.title == "取消固定" } && answer.isDone)
        try await bench.act("unpin", on: pinned); #expect(answer.items.first?.pinnedAt == nil && bench.settings.pins.isEmpty)
        #expect(bench.index.applied.count == 1)   // 索引不为它对账
    }
    @Test func 满八个不顶掉别的_底栏写先取消一个() async throws {
        for index in 0..<8 { pin("\(Self.work)/旧\(index).md", at: Double(index)) }
        bench.spotlight.set { $0.names = [[file(Self.price)]] }
        let row = try #require(try await bench.search("报价").items.first), before = bench.settings.pins
        let outcome = try await change("pin", row)
        #expect(outcome.text == "先取消固定一个" && outcome.keepsRow && outcome.undo == nil && bench.settings.pins == before)
    }
    @Test func 文件夹里的应用不在这里固定() async throws {
        put(Self.folder + "/甲.app", 5, kind: .folder)
        let row = try #require(try await bench.start("", [FileToken.place(.init(root: nil, path: Self.folder)).token]).followed().items.first)
        #expect(row.title == "甲.app" && !row.actions.contains { $0.id == "pin" })
    }

    // MARK: 次序

    @Test func 同级里固定的在常用的前_不越级_名额以外的也找得到() async throws {
        let names = ["报价.md", "报价单.md", "报价单二.md", "报价单最终版.md", "新报价.md"].map { Self.work + "/" + $0 }
        for (index, path) in names.enumerated() { put(path, UInt64(index + 1)) }
        bench.spotlight.set { $0.names = [names.map { file($0) }] }
        bench.settings.opens.add(names[2], id: "file"); pin(names[3]); pin(names[4])
        #expect(try await bench.search("报价").titles == ["报价.md", "报价单最终版.md", "报价单二.md", "报价单.md", "新报价.md"])
        let long = Self.work + "/报价单 二零二六年最终确认的那一版.md"
        put(long, 7); pin(long)
        bench.spotlight.set { $0.names = [] }
        bench.index.answer = { _ in IndexAnswer(hits: (0..<200).map { FileHit(path: "\(Self.work)/报价\($0).md", kind: .file, level: 1, root: bench.workID, inode: UInt64($0 + 100)) }, counts: [.files: SearchCount(value: 200, isExact: false)]) }
        #expect(try await bench.search("报价").titles.prefix(3).contains("报价单 二零二六年最终确认的那一版.md"))
    }

    // MARK: 存

    @Test func 旧偏好读得出来_固定的缺字段只丢那一条() throws {
        var settings = FilesSettings()
        settings.roots = [RootRecord(title: "工作", path: Self.work, volume: "v", relative: "w")]
        let old = try JSONEncoder().encode(settings); #expect(!String(decoding: old, as: UTF8.self).contains("pinnedFiles"))
        #expect(FilesSettings.load(MemoryPreferences(old)) == settings)
        settings.pins = ["甲", "乙", "丙"].map { PinnedFile(place: SavedPlace(VolumeSpot(volume: "v", relative: $0), path: "/" + $0), isFolder: false, pinnedAt: Date(timeIntervalSince1970: 5)) }
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any]), pins = try #require(json["pinnedFiles"] as? [[String: Any]])
        pins[1]["pinnedAt"] = nil; json["pinnedFiles"] = pins
        let read = FilesSettings.load(MemoryPreferences(try JSONSerialization.data(withJSONObject: json)))
        #expect(read.pins.map(\.place.name) == ["甲", "丙"] && read.roots == settings.roots)
        json["pinnedFiles"] = "坏了"
        let broken = FilesSettings.load(MemoryPreferences(try JSONSerialization.data(withJSONObject: json))); #expect(broken.pins.isEmpty && broken.roots == settings.roots)
    }
    @Test func 记录跟着改_里面的也一起_不相干的不动() {
        func place(_ relative: String) -> PinnedFile { PinnedFile(place: SavedPlace(VolumeSpot(volume: "v", relative: relative), path: "/盘/" + relative), isFolder: false, pinnedAt: .distantPast) }
        var settings = FilesSettings()
        settings.pins = ["甲", "甲/里/丙.md", "甲二", "乙/里/丙.md"].map(place)
        settings.follow(from: VolumeSpot(volume: "v", relative: "甲"), to: VolumeSpot(volume: "新", relative: "乙"), path: "/新盘/乙")
        #expect(settings.pins.map(\.place.path) == ["/新盘/乙", "/新盘/乙/里/丙.md", "/盘/甲二", "/盘/乙/里/丙.md"] && settings.pins.map(\.place.name) == ["乙", "丙.md", "甲二", "丙.md"])
        settings.pins = ["甲", "乙"].map(place)
        settings.follow(from: VolumeSpot(volume: "v", relative: "甲"), to: VolumeSpot(volume: "v", relative: "乙"), path: "/盘/乙")
        #expect(settings.pins.map(\.id) == ["v/乙"])
    }
}

/// 真的磁盘，只在自己建的临时目录里。
@MainActor @Suite final class 固定的在真的磁盘上 {
    private let bench = FilesBench(), root: String, disk = SystemFileDisk()
    init() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SearchPins-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "工作/客户"), withIntermediateDirectories: true)
        let real = try #require(realpath(folder.path, nil)); defer { free(real) }
        root = String(cString: real)
        try Data("内容".utf8).write(to: URL(filePath: root + "/工作/客户/报价.md"))
        bench.bench.capabilities.register(.fileDisk) { _ in SystemFileDisk() }
    }
    isolated deinit { try? FileManager.default.removeItem(atPath: root) }

    @Test func 位置来回换得回原路径_不看还在不在_链接说它自己() throws {
        let path = root + "/工作/客户/报价.md", spot = try #require(disk.spot(of: path))
        #expect(!spot.volume.isEmpty && spot.relative.hasSuffix("工作/客户/报价.md") && disk.path(of: spot) == path)
        try FileManager.default.removeItem(atPath: path); #expect(disk.spot(of: path) == spot && disk.path(of: spot) == path)
        try FileManager.default.createSymbolicLink(atPath: root + "/链接", withDestinationPath: root + "/工作")
        #expect(disk.spot(of: root + "/链接")?.relative.hasSuffix("/链接") == true && disk.spot(of: root + "/没有/甲") == nil)
        #expect(disk.path(of: VolumeSpot(volume: "没插的盘", relative: "甲")) == nil)
        let whole = try #require(disk.spot(of: "/")); #expect(whole.relative.isEmpty && disk.path(of: whole) == "/")
    }
    /// 刚打开的「固定」一组里做；撤销跟着回去；移动文件夹时里面的也跟着。
    @Test func 改名移动后记录跟着改_撤销也回去() async throws {
        let folder = root + "/工作/客户", path = folder + "/报价.md"
        bench.settings.pins = try [(folder, true), (path, false)].map { PinnedFile(place: SavedPlace(try #require(disk.spot(of: $0.0)), path: $0.0), isFolder: $0.1) }
        func paths() -> [String] { bench.settings.pins.map { String($0.place.path.dropFirst(root.count)) } }
        func row(_ index: Int) async throws -> SearchResult {
            let row = try await bench.start("").followed().items[index]
            #expect(await row.verify?() == nil); return row
        }
        guard case .edit(let edit)? = try await row(1).actions.first(where: { $0.id == "rename" })?.effect else { return #expect(Bool(false)) }
        #expect(await edit.validate("报价.MD") == nil)   // 只改大小写，看到的是它自己
        let renamed = try await edit.commit("报价二.md")
        #expect(paths() == ["/工作/客户", "/工作/客户/报价二.md"] && bench.settings.pins[1].place.name == "报价二.md")
        try await renamed.undo?(); #expect(paths() == ["/工作/客户", "/工作/客户/报价.md"])

        bench.fakes.files.onPick = { [root] _ in URL(filePath: root) }
        guard case .change(let move)? = try await row(0).actions.first(where: { $0.id == "move" })?.effect else { return #expect(Bool(false)) }
        let moved = try await move(); #expect(paths() == ["/客户", "/客户/报价.md"] && bench.settings.pins.allSatisfy { disk.path(of: $0.place.spot) == $0.place.path })
        #expect(try await bench.start("").followed().titles == ["客户", "报价.md"])
        try await moved.undo?(); #expect(paths() == ["/工作/客户", "/工作/客户/报价.md"])
    }
    /// 面板一直开着：里面那个还是原来那一行，路径换成新的，接着能用。
    @Test func 改了文件夹的名_同组里它里面的接着能用() async throws {
        let folder = root + "/工作/客户", path = folder + "/报价.md", session = UUID()
        bench.settings.pins = try [(folder, true), (path, false)].map { PinnedFile(place: SavedPlace(try #require(disk.spot(of: $0.0)), path: $0.0), isFolder: $0.1) }
        let answer = try await bench.start("", session: session).followed(), rows = answer.items
        func rename(_ name: String, _ answer: FilesBench.Answer) async throws -> SearchOutcome {
            #expect(await answer.items[0].verify?() == nil)
            guard case .edit(let edit)? = answer.items[0].actions.first(where: { $0.id == "rename" })?.effect else { throw ActionError.notAccepted }
            return try await edit.commit(name)
        }
        let renamed = try await rename("客户二", answer), now = root + "/工作/客户二/报价.md"
        #expect(answer.titles == ["客户二", "报价.md"] && answer.items.map(\.id) == rows.map(\.id) && answer.items[1].quickLook?.path == now)
        try await bench.act("open", on: rows[1]); try await bench.act("open", on: answer.items[1])   // 旧的那份行也认
        #expect(bench.fakes.files.opened.map(\.path) == [now, now])
        try await renamed.undo?()
        let again = try await bench.start("", session: session).followed()   // 撤销后面板会重问
        #expect(again.titles == ["客户", "报价.md"] && again.items.map(\.id) == rows.map(\.id)); #expect(await again.items[1].verify?() == nil)
        // 改了两次名再取消固定，去掉的是它。
        _ = try await rename("客户三", again); _ = try await rename("客户四", again)
        guard case .run(let unpin)? = again.items[0].actions.first(where: { $0.id == "unpin" })?.effect else { return #expect(Bool(false)) }
        try await unpin(); #expect(bench.settings.pins.map(\.place.path) == [root + "/工作/客户四/报价.md"])
    }
    /// 换个应用存盘多半是写新的、换掉旧的。
    @Test func 存盘换掉了原文件仍打得开() async throws {
        let path = root + "/工作/客户/报价.md"
        bench.settings.pins = [PinnedFile(place: SavedPlace(try #require(disk.spot(of: path)), path: path), isFolder: false)]
        let row = try #require(try await bench.start("").followed().items.first)
        try Data("新的".utf8).write(to: URL(filePath: root + "/临时")); _ = try FileManager.default.replaceItemAt(URL(filePath: path), withItemAt: URL(filePath: root + "/临时"))
        try await bench.act("open", on: row); #expect(bench.fakes.files.opened.map(\.path) == [path])
        // 移到废纸篓认的是现在这一份的文件号；记录不跟进废纸篓。
        #expect(await row.verify?() == nil)
        guard case .change(let trash)? = row.actions.first(where: { $0.id == "trash" })?.effect else { return #expect(Bool(false)) }
        _ = try await trash(); #expect(bench.fakes.fileWork.events == [.trash(URL(filePath: path))] && bench.settings.pins.map(\.place.path) == [path])
    }
}
