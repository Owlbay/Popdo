import Contracts
import Foundation
import SearchCommon
@testable import SearchIndex
import Testing
import ToolkitTestSupport

/// 全部在内存里的磁盘上做：没有系统检索，也不碰用户的任何文件夹。
@MainActor @Suite struct 目录索引 {
    let bench = IndexBench(), work = "/资料/工作"
    var world: World { bench.world }

    @Test func 名称_拼音_目录线索_后缀_排除都查得到_级别与共用规则一致() async throws {
        for path in ["合同/2026/租赁合同.pdf", "合同/2026/报价.xlsx", "设计/图标.png", "合同.md", "Contract.PDF", "合同/旧/租赁合同 草稿.pdf"] { world.make(work + "/" + path) }
        bench.add(work, "工作目录")
        #expect(try await bench.matches(work))
        #expect(try await bench.paths("合同") == [work + "/合同", work + "/合同.md", work + "/合同/2026/租赁合同.pdf", work + "/合同/旧/租赁合同 草稿.pdf"])
        #expect(try await bench.query("合同").hits.map(\.level) == [0, 0, 3, 3])
        #expect(try await bench.paths("zlht") == [work + "/合同/2026/租赁合同.pdf", work + "/合同/旧/租赁合同 草稿.pdf"])
        #expect(try await bench.paths("zulin") == [work + "/合同/2026/租赁合同.pdf", work + "/合同/旧/租赁合同 草稿.pdf"])
        #expect(try await bench.paths("contract").map { ($0 as NSString).lastPathComponent } == ["Contract.PDF"])
        #expect(try await bench.paths("2026/租赁") == [work + "/合同/2026/租赁合同.pdf"])
        #expect(try await bench.paths("工作目录/2026/报价") == [work + "/合同/2026/报价.xlsx"])   // 根目录的显示名也是线索
        #expect(try await bench.paths("hetong/租赁 -草稿") == [work + "/合同/2026/租赁合同.pdf"])
        #expect(try await bench.paths("2026/合同/租赁").isEmpty)   // 线索有先后
        #expect(Set(try await bench.paths("ext:pdf")) == [work + "/合同/2026/租赁合同.pdf", work + "/合同/旧/租赁合同 草稿.pdf", work + "/Contract.PDF"])
        #expect(try await bench.paths("合同", onlyFolders: true) == [work + "/合同"])
        #expect(try await bench.paths("%").isEmpty)
        let id = bench.settings.roots[0].id
        #expect(try await bench.paths("合同", place: .init(root: id, path: "合同/2026")) == [work + "/合同/2026/租赁合同.pdf"])
        #expect(try await bench.paths("合同/租赁", place: .init(root: id, path: "合同/2026")).isEmpty)   // 限定以外的上级不算线索
        #expect(try await bench.paths("2026/租赁", place: .init(root: id, path: "合同/2026")).count == 1)
        #expect(try await bench.query("合同", limit: 2).hits.map(\.level) == [0, 0])
        let hit = try #require(try await bench.query("报价").hits.first)
        #expect(hit.kind == .file && hit.size == 10 && hit.root == id && bench.index.isCurrent(hit))
        #expect(bench.status(id).display == .current && bench.status(id).count == 10 && bench.status(id).checkedAt != nil && bench.status(id).isWatched)
    }
    @Test func 不查找的都不收_改了规则跟着变_隐藏标志也认() async throws {
        for path in [".git/config", "node_modules/a.js", "源码/主.swift", "工具.app/Contents/Info.plist", "藏着/里面.txt", "临时.tmp", "云端/没下载.mov", "挂着的盘/别人的.txt"] { world.make(work + "/" + path) }
        world.change(work + "/藏着") { $0.isHidden = true }
        world.change(work + "/云端") { $0.isPlaceholder = true }
        world.change(work + "/挂着的盘") { $0.device = 99 }
        bench.settings.excludes.append(.suffix("tmp"))
        bench.add(work)
        #expect(try await bench.matches(work))
        #expect(Set(try bench.stored()) == [work + "/源码", work + "/源码/主.swift", work + "/云端", work + "/挂着的盘"])
        // 占位目录进去列就会触发下载。
        #expect(!world.listed.contains(work + "/云端") && !world.listed.contains { $0.contains("node_modules") })
        bench.settings.excludes = [.name("源码")]
        bench.index.apply(bench.settings)
        #expect(try await bench.matches(work))
        #expect(try await bench.paths("Info") == [work + "/工具.app/Contents/Info.plist"])   // 应用自己不列，里面的要列
        bench.settings.excludes = ExcludeRule.defaults
        await bench.restart()   // 关着的时候改的也要生效
        #expect(try await bench.matches(work))
    }
    @Test func 改名_移动_删除_换成同名的另一项都跟得上_移走的目录不重建() async throws {
        for index in 0..<20 { world.make(work + "/甲/子\(index)/文件\(index).txt") }
        world.make(work + "/乙/别的.txt")
        bench.add(work)
        #expect(try await bench.matches(work))
        func id(_ name: String) throws -> Int64? { try IndexReader.open(in: bench.folder)?.first("select id from entry where name = ?", .text(name)) { $0.int(0) } }
        let folder = try id("甲"), inside = try id("文件7.txt")
        world.move(work + "/甲", to: work + "/乙/丙")
        #expect(try await bench.matches(work))
        #expect(try id("丙") == folder && id("文件7.txt") == inside)   // 整棵领过来，只改了一行
        #expect(try await bench.paths("文件7") == [work + "/乙/丙/子7/文件7.txt"])
        world.move(work + "/乙/丙/子3", to: work + "/子3新")
        world.remove(work + "/乙/丙")
        world.make(work + "/乙/丙")   // 原处换成了文件
        #expect(try await bench.matches(work))
        world.move(work + "/乙", to: "/资料/外面")   // 移出去了
        #expect(try await bench.matches(work))
        world.move("/资料/外面", to: work + "/回来")
        #expect(try await bench.matches(work))
        #expect(bench.status(bench.settings.roots[0].id).count == world.expected(work).count)
    }

    @Test func 暂停期间不列目录也不听_照样查得到但标过期_已删的执行前拦下_继续后补上() async throws {
        world.make(work + "/合同/甲.txt"); world.make(work + "/合同/乙.txt")
        let id = bench.add(work)
        #expect(try await bench.matches(work))
        #expect(world.streamCount == 1 && bench.held == ["目录监听"])
        bench.pause(true)
        #expect(bench.status(id).display == .paused)
        await bench.settled()
        #expect(world.streamCount == 0 && bench.held.isEmpty)
        world.forget()
        world.remove(work + "/合同/甲.txt"); world.make(work + "/合同/丙.txt"); world.make(work + "/新目录/丁.txt")
        let answer = try await bench.query("甲")
        #expect(answer.hits.map(\.name) == ["甲.txt"] && answer.stale == [id] && !bench.index.isCurrent(answer.hits[0]))
        #expect(try await bench.paths("丙").isEmpty)
        #expect(world.listed.isEmpty && world.starts.isEmpty)
        bench.pause(false)
        #expect(try await bench.matches(work))
        #expect(world.listed.count <= 6)   // 只补改动过的，不从头来
        #expect(try await bench.query("丙").stale.isEmpty)
    }
    @Test func 系统暂缓时不派下一批_放行接着做_不动用户的暂停() async throws {
        for index in 0..<30 { world.make(work + "/目录\(index)/文件.txt") }
        world.make("/资料/另一个/文件.txt")
        bench.pressure.set([.memory])
        let id = bench.add(work), other = bench.add("/资料/另一个")
        #expect(await bench.until { bench.status(id).display == .deferred(.memory) })
        #expect(world.listed.isEmpty && bench.held.contains("目录索引"))
        #expect(try await bench.query("文件").incomplete == [id, other])
        bench.pause(true, other)
        bench.pressure.set([])
        #expect(await bench.until { bench.status(id).display == .current })
        #expect(bench.status(other).display == .paused && !world.listed.contains { $0.hasPrefix("/资料/另一个") })
        // 暂缓着的时候用户按了暂停，放行后也不动。
        bench.pressure.set([.memory])
        bench.pause(false, other)
        #expect(await bench.until { bench.status(other).display == .deferred(.memory) })
        bench.pause(true)
        #expect(await bench.settled())
        bench.pressure.set([])
        await bench.settled()
        #expect(!world.listed.contains { $0.hasPrefix("/资料/另一个") } && bench.status(other).display == .paused)
        bench.pause(false)
        #expect(try await bench.matches(work, "/资料/另一个"))
        // 暂缓着也关得掉。
        bench.pressure.set([.memory])
        world.make(work + "/又一个.txt")
        #expect(await bench.until { bench.status(id).display == .deferred(.memory) })
        await bench.index.shutdown()
        #expect(bench.held.isEmpty && world.streamCount == 0)
    }
    @Test func 收回权限后里面的名称当场查不到_给回来又有() async throws {
        world.make(work + "/合同/甲.txt"); world.make("/资料/别处/甲.txt")
        let id = bench.add(work); bench.add("/资料/别处")
        #expect(try await bench.matches(work, "/资料/别处"))
        let old = try #require(try await bench.query("甲").hits.first { $0.root == id })
        world.change(work, quietly: true) { $0.isDenied = true }   // 没有任何通知
        let answer = try await bench.query("甲")
        #expect(answer.hits.map(\.path) == ["/资料/别处/甲.txt"] && answer.hidden == [id: .denied])
        #expect(bench.status(id).display == .denied && !bench.index.isCurrent(old))
        await bench.settled()
        #expect(try await bench.query("乙").hidden.isEmpty)   // 没有命中就不提
        world.change(work, quietly: true) { $0.isDenied = false }
        bench.index.refresh(id)
        #expect(try await bench.matches(work, "/资料/别处"))
        #expect(try await bench.paths("甲").count == 2)
        // 里面的一个目录读不了：只少它里面的。
        world.change(work + "/合同") { $0.isDenied = true }
        #expect(try await bench.matches(work, "/资料/别处"))
        #expect(await bench.until { bench.status(id).display == .unreadable })
        world.change(work + "/合同", quietly: true) { $0.isDenied = false }
        bench.index.refresh(id)
        #expect(try await bench.matches(work, "/资料/别处"))
        #expect(await bench.until { bench.status(id).display == .current })
    }
    @Test func 拔盘就隐藏_同名的另一块不顶替_插回来补上改动() async throws {
        world.addDisk("甲盘", at: "/Volumes/归档")
        world.make("/Volumes/归档/照片/海边.jpg"); world.make("/Volumes/归档/账本.txt")
        let id = bench.add("/Volumes/归档")
        #expect(try await bench.matches("/Volumes/归档"))
        #expect(bench.status(id).symbol == "externaldrive")
        let hit = try #require(try await bench.query("海边").hits.first)
        world.mount("甲盘", false)
        #expect(await bench.until { bench.status(id).display == .offline })
        #expect(try await bench.query("海边").hidden == [id: .offline] && !bench.index.isCurrent(hit) && world.streamCount == 0)
        world.addDisk("乙盘", at: "/Volumes/归档"); world.make("/Volumes/归档/照片/海边.jpg")
        world.mount("乙盘", true)
        await bench.settled()
        #expect(bench.status(id).display == .offline)
        #expect(try await bench.query("海边").hits.isEmpty)
        world.mount("乙盘", false)
        world.mount("甲盘", true, at: "/Volumes/归档 1")   // 换了挂载点
        world.make("/Volumes/归档 1/照片/山里.jpg")
        #expect(try await bench.matches("/Volumes/归档 1"))
        #expect(try await bench.paths("山里") == ["/Volumes/归档 1/照片/山里.jpg"])
        #expect(bench.status(id).path == "/Volumes/归档 1")
    }
    @Test func 重启只补改动_事件记录断了就全部重看_目录不在了能认出来() async throws {
        for index in 0..<40 { world.make(work + "/目录\(index)/文件.txt") }
        let id = bench.add(work)
        #expect(try await bench.matches(work))
        await bench.restart { world.forget(); world.make(work + "/目录3/新的.txt"); world.move(work + "/目录5", to: work + "/改名") }
        #expect(try await bench.matches(work))
        #expect(world.listed.count < 10, "\(world.listed.count)")
        await bench.restart { world.forget(); world.make(work + "/目录4/新的.txt"); world.loseHistory() }
        #expect(try await bench.matches(work))
        #expect(world.listed.count >= 40)
        world.losesDetails = true
        world.make(work + "/目录6/没说清.txt"); world.move(work + "/目录7", to: work + "/目录8/里面")
        #expect(try await bench.matches(work))
        world.losesDetails = false
        world.move(work, to: "/资料/搬走了")
        #expect(await bench.until { bench.status(id).display == .missing })
        #expect(try await bench.query("没说清").hidden == [id: .missing])
        // 重新选到新位置：编号不变，凭文件号整棵领回来。
        bench.settings.roots[0].path = "/资料/搬走了"; bench.settings.roots[0].relative = "资料/搬走了"
        bench.index.apply(bench.settings)
        #expect(try await bench.matches("/资料/搬走了"))
        #expect(try await bench.paths("没说清") == ["/资料/搬走了/目录6/没说清.txt"])
    }
    @Test func 套着的目录各走各的_移除外层留下内层_清除后从头来() async throws {
        world.make(work + "/外.txt"); world.make(work + "/合同/甲.txt"); world.make(work + "/合同/旧/乙.txt")
        let outer = bench.add(work), inner = bench.add(work + "/合同", "我的合同")
        #expect(try await bench.matches(work))
        #expect(world.streamCount == 1)   // 里外只听一条
        #expect(try await bench.query("甲").hits.map(\.root) == [inner])
        #expect(try await bench.paths("我的合同/乙") == [work + "/合同/旧/乙.txt"])
        #expect(await bench.until { bench.status(inner).count == 3 && bench.status(outer).count == 5 })
        bench.pause(true, outer)   // 只暂停外层：内层接着听
        await bench.settled()
        #expect(world.streamCount == 1)
        world.make(work + "/合同/丙.txt")
        #expect(await bench.until { bench.status(inner).count == 4 })
        #expect(try await bench.query("丙").stale.isEmpty)
        #expect(try await bench.query("外").stale == [outer])
        bench.remove(outer)
        #expect(try await bench.matches(work + "/合同"))
        #expect(try await bench.paths("外").isEmpty)
        #expect(bench.status(inner).count == 4)
        world.forget()
        let again = bench.add(work)   // 再加回来
        #expect(try await bench.matches(work))
        world.forget()
        try await bench.index.clear()
        #expect(try await bench.matches(work))
        #expect(world.listed.contains(work + "/合同/旧") && bench.status(again).display == .current)
        // 用户暂停着的，清除后不会自己扫。
        bench.pause(true); await bench.settled(); world.forget()
        try await bench.index.clear(); await bench.settled()
        #expect(world.listed.isEmpty && bench.status(again).count == 0)
        #expect(try await bench.paths("甲").isEmpty)
        bench.settings.roots = []; bench.index.apply(bench.settings); await bench.settled()
        #expect(try bench.stored().isEmpty && bench.held.isEmpty)
    }
    @Test func 重建时旧结果照样查得到_走不到的旧行最后清掉() async throws {
        for index in 0..<60 { world.make(work + "/目录\(index)/文件\(index).txt") }
        let id = bench.add(work)
        #expect(try await bench.matches(work))
        let gate = DispatchSemaphore(value: 0), arrived = StopFlag()
        world.locked { world.onList = { if $0.hasSuffix("目录30") { arrived.raise(); gate.wait() } } }
        bench.index.rebuild(id)
        #expect(await bench.until { arrived.isRaised })
        let hits = try await bench.query("文件", limit: 500)
        #expect(hits.hits.count == 60 && hits.incomplete == [id])
        #expect(await bench.until { bench.status(id).display == .rebuilding })
        gate.signal()
        world.locked { world.onList = nil }
        #expect(try await bench.matches(work))
        #expect(bench.status(id).display == .current && bench.status(id).total == nil && bench.status(id).count == 120)
    }
    @Test func 任何时候断电_重开后仍与全量一致() async throws {
        var random = Dice(seed: 7)
        for index in 0..<300 { world.make(work + "/区\(index % 7)/目录\(index)/文件\(index).txt") }
        bench.add(work)
        for round in 0..<6 {
            // 等它做到一半，把库原样抄走，相当于这一刻断电。
            let target = world.locked { world.listed.count } + Int.random(in: 5...60, using: &random)
            _ = await bench.until { world.locked { world.listed.count } >= target || bench.index.isIdle }
            let copy = FileManager.default.temporaryDirectory.appending(path: "断电-\(UUID().uuidString)")
            let folder = bench.folder
            try FileManager.default.copyItem(at: folder, to: copy)
            defer { try? FileManager.default.removeItem(at: copy) }
            await bench.restart {
                try! FileManager.default.removeItem(at: folder)
                try! FileManager.default.moveItem(at: copy, to: folder)
                world.make(work + "/区\(round)/新\(round).txt"); world.move(work + "/区\(round)", to: work + "/区\(round)改\(round)")
            }
            if round % 2 == 1 { bench.index.rebuild(bench.settings.roots[0].id) }
        }
        #expect(try await bench.matches(work))
    }
    @Test func 库坏了自己重来_新版本的不碰_写不进去停下等重试() async throws {
        world.make(work + "/甲.txt")
        let id = bench.add(work)
        #expect(try await bench.matches(work))
        let file = bench.folder.appending(path: Schema.file)
        await bench.restart {
            for file in Schema.files(in: bench.folder).dropFirst() { try? FileManager.default.removeItem(at: file) }
            try! Data(repeating: 0x5A, count: 40_000).write(to: file)
        }
        #expect(try await bench.matches(work))
        #expect(!FileManager.default.fileExists(atPath: Schema.files(in: bench.folder)[3].path))
        await bench.restart { try! Database(file).run("pragma user_version = 99") }
        #expect(await bench.until { bench.status(id).display == .newer })
        #expect(try Database(file).first("pragma user_version") { $0.int(0) } == 99 && world.streamCount == 0)
        let answer = try await bench.query("甲")
        #expect(answer.hits.isEmpty && answer.incomplete.isEmpty && answer.stopped == [id])   // 没有在扫，不能说「还没扫描完」
        bench.index.rebuild(id)
        #expect(try await bench.matches(work))
        #expect(try await bench.query("甲").stopped.isEmpty)
        await bench.index.shutdown()
        bench.bench.fakes.folders.error = .failed(.file, "无法创建数据目录")
        await bench.restart()
        #expect(await bench.until { bench.status(id).display == .failed })
        let small = try Database(bench.bench.fakes.folders.root.appending(path: "满"))
        try small.run("create table t(x text)"); try small.run("pragma max_page_count = 2")
        #expect(throws: StoreFailure.full) { try small.run("insert into t values(?)", .text(String(repeating: "满", count: 9000))) }
        #expect(bench.held.isEmpty)
        bench.bench.fakes.folders.error = nil
        bench.index.refresh(id)
        #expect(try await bench.matches(work))
        #expect(bench.status(id).display == .current)
    }
    @Test func 事件写库失败不算听到_只在别的目录上重试_重启后也不漏() async throws {
        world.make("/资料/甲区/旧.txt"); world.make("/资料/乙区/旧.txt")
        let first = bench.add("/资料/甲区"), second = bench.add("/资料/乙区")
        #expect(try await bench.matches("/资料/甲区", "/资料/乙区"))
        let blocker = try Database(bench.folder.appending(path: Schema.file))
        try blocker.run("begin immediate")   // 占住写锁，写库就会失败
        world.make("/资料/甲区/丢了的.txt")
        #expect(await bench.until { bench.index.failure != nil })
        try blocker.run("rollback")
        await bench.settled()
        #expect(bench.status(first).display == .failed && bench.status(second).display == .failed)
        #expect(try await bench.query("丢了的").stopped == [first, second])
        bench.index.refresh(second)
        #expect(try await bench.matches("/资料/甲区", "/资料/乙区"))
        #expect(try await bench.paths("丢了的") == ["/资料/甲区/丢了的.txt"] && bench.status(first).display == .current)
        await bench.restart()
        #expect(try await bench.matches("/资料/甲区", "/资料/乙区"))
    }
    @Test func 只改了大小写_照新写法接着听_行都留着_离线时不当成搬家() async throws {
        world.addDisk("甲盘", at: "/Volumes/归档")
        let old = "/Volumes/归档/area/work", new = "/Volumes/归档/area/Work"
        for index in 0..<10 { world.make(old + "/inner/目录\(index)/文件.txt") }
        let outer = bench.add(old), inner = bench.add(old + "/inner")
        #expect(try await bench.matches(old))
        func id(_ name: String) throws -> Int64? { try IndexReader.open(in: bench.folder)?.first("select id from entry where name = ?", .text(name)) { $0.int(0) } }
        let row = try id("目录3")
        world.move(old, to: new)
        #expect(try await bench.matches(new))
        world.make(new + "/two.txt"); world.make(new + "/inner/three.txt")
        #expect(try await bench.matches(new))
        #expect(try await bench.paths("three") == [new + "/inner/three.txt"] && bench.status(outer).path == new && bench.status(outer).isWatched && bench.status(inner).isWatched)
        #expect(try id("目录3") == row)
        #expect(try id("work") == nil)
        #expect(try id("Work") != nil)
        // 盘不在时看不到真实写法，偏好里还是旧的：不能当成搬走了删掉重扫。
        await bench.restart { world.mount("甲盘", false) }
        await bench.settled()
        #expect(bench.status(outer).display == .offline)
        #expect(try id("目录3") == row)
        // 关着时又改了中间一级和里面那个。
        await bench.restart { world.mount("甲盘", true); world.move(new + "/inner", to: new + "/Inner"); world.move("/Volumes/归档/area", to: "/Volumes/归档/Area"); world.make("/Volumes/归档/Area/Work/Inner/four.txt") }
        let last = "/Volumes/归档/Area/Work"
        #expect(try await bench.matches(last))
        #expect(try await bench.query("four").hits.map(\.root) == [inner])
        #expect(try id("目录3") == row)
        world.move(last + "/Inner", to: last + "/INNER"); world.make(last + "/INNER/five.txt")
        #expect(try await bench.matches(last))
        #expect(await bench.until { bench.status(inner).path == last + "/INNER" && bench.status(inner).count == world.expected(last + "/INNER").count })
        bench.pause(true, outer); await bench.settled()   // 只剩里面那个在听
        world.move(last + "/INNER", to: last + "/inner"); world.make(last + "/inner/six.txt")
        #expect(await bench.until { bench.status(inner).path == last + "/inner" })
        await bench.settled()
        #expect(try await bench.paths("six") == [last + "/inner/six.txt"])
        #expect(try await bench.paths("four") == [last + "/inner/four.txt"])
        bench.pause(false)
        #expect(try await bench.matches(last))
    }
    @Test func 认不得文件号的盘上只改了大小写_当作新的重扫() async throws {
        world.addDisk("闪存", at: "/Volumes/闪存", hasStableIDs: false)
        world.make("/Volumes/闪存/work/一.txt")
        bench.add("/Volumes/闪存/work")
        #expect(try await bench.matches("/Volumes/闪存/work"))
        world.move("/Volumes/闪存/work", to: "/Volumes/闪存/Work"); world.make("/Volumes/闪存/Work/二.txt")
        #expect(try await bench.matches("/Volumes/闪存/Work"))
    }
    @Test func 移走停稳了又移回来_权限给回来_一查就接上() async throws {
        world.make(work + "/甲.txt")
        let id = bench.add(work)
        #expect(try await bench.matches(work))
        world.move(work, to: "/资料/临时挪开")
        #expect(await bench.until { bench.status(id).display == .missing })
        await bench.settled()
        #expect(try await bench.query("甲").hidden == [id: .missing] && world.streamCount == 0)
        world.make("/资料/临时挪开/乙.txt"); world.move("/资料/临时挪开", to: work)
        await bench.settled()
        #expect(bench.status(id).display == .missing)   // 没有通知，也不轮询
        #expect(try await bench.paths("甲") == [work + "/甲.txt"])
        #expect(try await bench.matches(work))
        #expect(world.streamCount == 1 && bench.status(id).display == .current)
        world.change(work, quietly: true) { $0.isDenied = true }
        #expect(try await bench.query("甲").hidden == [id: .denied])
        await bench.settled()
        world.change(work, quietly: true) { $0.isDenied = false }
        #expect(try await bench.paths("乙") == [work + "/乙.txt"])
    }
    @Test func 隐藏目录里的改动不写库_取消隐藏后照收() async throws {
        world.make(work + "/Library/Caches/甲.db"); world.make(work + "/node_modules/a.js"); world.make(work + "/合同/甲.txt")
        world.change(work + "/Library") { $0.isHidden = true }
        bench.add(work)
        #expect(try await bench.matches(work))
        func heard() throws -> Int64? { try IndexReader.open(in: bench.folder)?.first("select last_event from root") { $0.int(0) } }
        let before = try heard()
        for index in 0..<10 { world.make(work + "/Library/Caches/甲.db"); world.make(work + "/Library/新\(index)/乙.db"); world.make(work + "/node_modules/a.js"); await bench.settled() }
        #expect(before != nil)
        #expect(try heard() == before)
        world.make(work + "/合同/丙.txt")
        #expect(try await bench.matches(work))
        #expect(try heard() != before)
        world.change(work + "/Library") { $0.isHidden = false }
        world.make(work + "/Library/Caches/丁.db")
        #expect(try await bench.matches(work))
        #expect(try await bench.paths("丁") == [work + "/Library/Caches/丁.db"])
        world.change(work + "/Library") { $0.isHidden = true }
        #expect(try await bench.matches(work))
    }
    @Test func 认不得文件号的盘与网络盘_不认领_网络盘不监听只手动刷新() async throws {
        world.addDisk("闪存", at: "/Volumes/闪存", hasStableIDs: false); world.addDisk("nas", at: "/Volumes/共享", isLocal: false, hasStableIDs: false)
        world.make("/Volumes/闪存/甲/一.txt"); world.make("/Volumes/共享/乙/二.txt")
        bench.add("/Volumes/闪存")
        let shared = bench.add("/Volumes/共享/乙")
        #expect(try await bench.matches("/Volumes/闪存", "/Volumes/共享/乙"))
        #expect(world.streamCount == 1 && !bench.status(shared).isWatched)
        world.move("/Volumes/闪存/甲", to: "/Volumes/闪存/丙"); world.make("/Volumes/共享/乙/三.txt")
        #expect(await bench.until { (try? bench.stored().contains("/Volumes/闪存/丙/一.txt")) == true })
        await bench.settled()
        #expect(try await bench.paths("三").isEmpty)
        bench.index.refresh(shared)
        #expect(try await bench.matches("/Volumes/闪存", "/Volumes/共享/乙"))
    }
    @Test func 取消的查询当场停_空闲时账上只剩监听() async throws {
        for index in 0..<200 { world.make(work + "/文件\(index).txt") }
        bench.add(work)
        #expect(try await bench.matches(work))
        let index = bench.index, task = Task { try await index.query(FileQuery(words: ["文件"]), limit: 10) }
        task.cancel()
        await #expect(throws: ActionError.cancelled) { try await task.value }
        #expect(try await bench.query("文件", limit: 10).hits.count == 10)
        bench.index.searchEnded()
        #expect(bench.held == ["目录监听"] && bench.pressure.observerCount == 0)
        #expect(try await bench.query("文件1.txt").hits.count == 1)
    }
    @Test func 扫到一半举旗就停_同一条连接还能接着查() async throws {
        let database = try Database(bench.folder.appending(path: "大表"))
        try database.run("create table t(x integer)")
        try database.run("insert into t with recursive n(i) as (values(1) union all select i + 1 from n where i < 50000) select i from n")
        let flag = StopFlag()
        var seen = 0
        #expect(throws: StoreFailure.interrupted) {
            try database.interruptible(by: flag) { try database.each("select x from t") { _ in seen += 1; if seen == 10 { flag.raise() }; return true } }
        }
        #expect(seen >= 10 && seen < 5000, "\(seen)")
        #expect(try database.first("select count(*) from t") { $0.int(0) } == 50_000)

        for index in 0..<3000 { world.make(work + "/文件\(index).txt") }
        let id = bench.add(work)
        #expect(try await bench.matches(work))
        // 过了开头那次检查才取消：只有扫描中途的打断拦得住。
        let reader = IndexReader(folder: bench.folder, disk: world), late = StopFlag(), roots = [RootView(id: id, title: "工作", path: work, display: .current, isPaused: false, isLocal: true)]
        world.locked { world.onEnter = { late.raise() } }
        await #expect(throws: StoreFailure.interrupted) { _ = try await reader.find(FileQuery(words: ["文件"]), limit: 10, in: roots, by: late) }
        world.locked { world.onEnter = nil }
        #expect(try await reader.find(FileQuery(words: ["文件"]), limit: 10, in: roots, by: StopFlag()).hits.count == 10)
        await reader.close()
    }

    /// 几百步随机改动，夹着丢细节、暂停、重启、换记录，每一段之后都与全量枚举逐条对。
    @Test(arguments: 1...12) func 随机改动之后与全量一致(seed: UInt64) async throws {
        var random = Dice(seed: seed), made = 0
        bench.settings.excludes = [ExcludeRule.defaults, [], ExcludeRule.defaults.filter { $0 != .packages }][Int(seed % 3)]
        // 后两行是内置规则认的文件夹与标志。
        let names = ["合同", "设计", "报价", "node_modules", ".藏", "工具.app", "a", "b", "图.png", "临时",
                     "target", "build", "dist", "vendor", "out", "DerivedData", "Pods", "ProjectSettings",
                     "Cargo.toml", "package.json", "index.html", "go.mod", "modules.txt", "CMakeCache.txt", "conda-meta", "history", "ModuleCache.noindex", "App.xcodeproj", ".git", "CACHEDIR.TAG"]
        let tag = try #require(CacheRule.named("tagged")?.cases[0].signs[0].tag?.prefix)
        for _ in 0..<40 { made += 1; world.make(work + "/起始\(Int.random(in: 0..<6, using: &random))/\(names.randomElement(using: &random)!)\(made)/文件.txt") }
        bench.add(work)
        let inner = bench.add(work + "/起始1", "内层")
        var isInnerThere = true, caches: [UUID: String] = [:]
        /// 单独添加的目录和它的上级不能动，动了就要重新选。
        func isKept(_ path: String) -> Bool { ([work + "/起始1"] + caches.values).contains { $0 == path || $0.hasPrefix(path + "/") } }
        for step in 0..<400 {
            let all = world.everything(below: work), folders = [work] + all.filter(\.isFolder).map(\.path)
            made += 1
            let name = Bool.random(using: &random) ? names.randomElement(using: &random)! : "\(names.randomElement(using: &random)!)\(made)"
            switch Int.random(in: 0..<24, using: &random) {
            case 0..<7: world.make(folders.randomElement(using: &random)! + "/" + name)
            case 7..<10: world.make(folders.randomElement(using: &random)! + "/" + name + "/深\(made)/里.txt")
            case 10..<16:
                guard let from = all.randomElement(using: &random), !isKept(from.path) else { break }
                let folder = folders.randomElement(using: &random)!, to = folder + "/" + name
                if folder == from.path || folder.hasPrefix(from.path + "/") || world.node(to) != nil { break }
                world.move(from.path, to: to)
            case 16..<18: if let gone = all.randomElement(using: &random), !isKept(gone.path) { world.remove(gone.path) }
            case 18: world.change(folders.randomElement(using: &random)!) { if $0.name != "工作" && $0.name != "起始1" && !names[18...].contains($0.name) { $0.isHidden.toggle() } }   // 标志藏起来就不在库里，开关规则组时认不出，要等下次核对到那里
            case 19..<22:
                // 标志在文件夹旁边或里面冒出来，或者没了。
                let folder = folders.randomElement(using: &random)!, sign = names[18...].randomElement(using: &random)!
                if world.node(folder + "/" + sign) != nil { if !isKept(folder + "/" + sign) { world.remove(folder + "/" + sign) } } else if sign == "conda-meta" { world.make(folder + "/conda-meta/history") } else {
                    world.make(folder + "/" + sign).text = Bool.random(using: &random) ? tag : ""
                }
            case 22: world.make(folders.randomElement(using: &random)! + "/" + names[10..<18].randomElement(using: &random)! + "/深\(made)/里.txt")
            default: world.losesDetails.toggle(); world.losesUpTo = Bool.random(using: &random) ? work : nil
            }
            if step % 7 == 0 { await Task.yield() }
            switch step {
            case 80, 240: bench.pause(true)
            case 110, 260: bench.pause(false)
            case 150: await bench.restart()
            case 200: await bench.restart { world.loseHistory() }
            case 300 where seed % 2 == 0: bench.remove(inner); isInnerThere = false
            // 单独添加一个缓存里的、一个缓存自己，过一阵移除。
            case 100, 170, 270:
                let marked = Set(world.survey(work, bench.settings.excludes, off: bench.settings.offCacheGroups, added: bench.settings.roots.map(\.path)).skipped).sorted()
                for path in [marked.randomElement(using: &random), folders.filter { folder in marked.contains { folder.hasPrefix($0 + "/") } }.randomElement(using: &random)] {
                    if let path, !Packages.contains(path), !bench.settings.roots.contains(where: { $0.path == path }), world.node(path) != nil { caches[bench.add(path)] = path }
                }
            case 220, 340: if let id = caches.keys.sorted(by: { $0.uuidString < $1.uuidString }).first { caches[id] = nil; bench.remove(id) }
            case 130, 210, 280: bench.settings.offCacheGroups = Set(CacheRule.Group.allCases.filter { _ in Int.random(in: 0..<4, using: &random) == 0 }); bench.index.apply(bench.settings)
            case 320: bench.index.rebuild(bench.settings.roots[0].id)
            case 60, 125, 140, 180, 230, 275, 299, 350: #expect(try await bench.matches(), "种子 \(seed) 第 \(step) 步")
            default: break
            }
        }
        #expect(try await bench.matches())
        func expected(_ root: String) -> Set<String> { world.expected(root, bench.settings.excludes, off: bench.settings.offCacheGroups, added: bench.settings.roots.map(\.path)) }
        #expect(await bench.until { bench.status(bench.settings.roots[0].id).count == expected(work).count })
        if isInnerThere { #expect(await bench.until { bench.status(inner).count == expected(work + "/起始1").count }) }
        let all = bench.settings.roots.reduce(into: Set<String>()) { $0.formUnion(expected($1.path)) }.union(caches.values)
        for (path, _) in world.everything(below: work).shuffled(using: &random).prefix(30) {
            let name = (path as NSString).lastPathComponent
            for place in [nil, FileQuery.Place(root: bench.settings.roots[0].id, path: "")] {   // 都在最外层里面，限定不限定应当一样
                let isThere = try await bench.index.query(FileQuery(words: [name], place: place), limit: 5000).hits.contains { $0.path == path }
                #expect(isThere == all.contains(path), "\(path)")
            }
        }
    }
}
struct Dice: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
