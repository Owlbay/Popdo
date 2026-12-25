import AppKit
import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 文件检索 {
    let bench = FilesBench()
    private static let home = FilesBench.home, work = FilesBench.work, contracts = FilesBench.contracts
    private var home: String { Self.home }
    private var work: String { Self.work }
    private var contracts: String { Self.contracts }

    // MARK: 范围与正文（A03）

    @Test func 两个目录同名文档_带目录标签只剩目标() async throws {
        bench.spotlight.set { $0.names = [[file("\(Self.home)/甲/报价单.pdf"), file("\(Self.home)/乙/报价单.pdf")]] }
        let both = try await bench.search("报价单")
        #expect(both.items.map(\.subtitle).sorted { $0! < $1! } == ["个人 / 乙", "个人 / 甲"] && both.isDone)
        #expect(try await bench.search("乙/报价单").items.map(\.id) == ["\(home)/乙/报价单.pdf"])
        #expect(try await bench.search("丙/报价单").items.isEmpty)
    }
    @Test func 只有正文含的词_开了正文才出现并标正文() async throws {
        bench.spotlight.set { $0.contents = [[file("\(Self.home)/甲/合作条款.docx", day: 1), file("\(Self.home)/付款方式.md")]]; $0.names = [[file("\(Self.home)/付款方式.md")]] }
        let off = try await bench.search("付款方式")
        #expect(off.titles == ["付款方式.md"] && off.last?.controls.isEmpty == true && bench.spotlight.get { $0.searches.map(\.inContents) } == [false])
        bench.settings.searchesContent = true
        let on = try await bench.search("付款方式")
        #expect(on.titles == ["付款方式.md", "合作条款.docx"] && on.items.map(\.level) == [0, 4])
        #expect(on.items[0].accessories.count == 1 && on.items[1].accessories.last == .tag("正文"))
        #expect(on.last?.controls.map(\.isOn) == [true] && on.last?.status == nil)
    }
    @Test func 正文没回来时先给名称_底栏写正在查正文() async throws {
        bench.settings.searchesContent = true
        bench.spotlight.set { $0.names = [[file("\(Self.home)/付款方式.md")]]; $0.holdsContents = true }
        let answer = try await bench.start("付款方式")
        #expect(await eventually { answer.titles == ["付款方式.md"] && bench.spotlight.get { !$0.held.isEmpty } })
        #expect(!answer.isDone && answer.last?.status == "正在查正文")
        bench.spotlight.release([file("\(home)/条款.docx")])
        await answer.task?.value
        #expect(answer.isDone && answer.titles == ["付款方式.md", "条款.docx"] && answer.last?.status == nil)
    }
    @Test func 正文开关只在开着时留着_关掉改的就是设置里那一个() async throws {
        #expect(try await bench.search("付款方式").last?.controls.isEmpty == true)   // 没有结果也不出现，从「筛选」里开
        bench.settings.searchesContent = true
        let answer = try await bench.search("付款方式"), control = try #require(answer.last?.controls.first)
        #expect(control.title == "正文" && control.isOn && answer.last?.controls.count == 1 && answer.items.isEmpty)
        bench.settings.excludes.append(.suffix("tmp"))
        control.toggle()
        #expect(!bench.settings.searchesContent && bench.settings.excludes.last == .suffix("tmp"))
    }

    // MARK: 两路合并（FIL-04）

    @Test func 两路同一路径只出一行_取较好的级别_留着文件号() async throws {
        try bench.addRoots()
        let path = "\(contracts)/2026/报价单.pdf", id = bench.contractsID
        bench.index.answer = { _ in IndexAnswer(hits: [FileHit(path: path, kind: .file, level: 0, root: id, inode: 7)]) }
        bench.settings.searchesContent = true
        bench.spotlight.set { $0.names = [[file(path, size: 1_200_000)]]; $0.contents = [[file(path)]] }
        let answer = try await bench.search("报价单")
        #expect(answer.items.count == 1 && answer.items[0].level == 0 && answer.items[0].subtitle == "合同 / 2026" && answer.items[0].details.last?.value == "1.2 MB")
        bench.disk.put(path); bench.index.replaced = [path]   // 索引命中的文件号还在，换成别的就认得出来
        await #expect(throws: ActionError.failed(.file, "文件不在原处了")) { try await bench.act("open", on: answer.items[0]) }
    }
    @Test func 次序先看级别_再看长短与日期_与到达先后无关() {
        let hits = [FileHit(path: "/a/报价单-二期.pdf", kind: .file, level: 1), FileHit(path: "/a/旧报价单.pdf", kind: .file, level: 3), FileHit(path: "/b/报价单.pdf", kind: .file, level: 0, modified: .init(timeIntervalSince1970: 1)),
                    FileHit(path: "/a/报价单.pdf", kind: .file, level: 0, modified: .init(timeIntervalSince1970: 1)), FileHit(path: "/c/报价单.pdf", kind: .file, level: 0, modified: .init(timeIntervalSince1970: 9))]
        for _ in 0..<10 {
            var merge = FileMerge()
            hits.shuffled().forEach { merge.add([$0]) }
            #expect(merge.sorted().map(\.path) == ["/c/报价单.pdf", "/a/报价单.pdf", "/b/报价单.pdf", "/a/报价单-二期.pdf", "/a/旧报价单.pdf"])
        }
        #expect(FileMerge((0..<80).map { FileHit(path: "/\($0)", kind: .file, level: 1) } + (0..<260).map { FileHit(path: "/夹\($0)", kind: .folder, level: 1) }).sorted().count == 280)   // 文件夹与文件各有各的名额
    }
    @Test func 换字才对上的再多_照原字对上的也先占名额() async throws {
        let long = "\(FilesBench.work)/项目评审会议界面截图（最终修订版第三稿）带批注.png", shots = (0..<250).map { "\(FilesBench.work)/截屏\($0).png" }
        let hits = shots.map { FileHit(path: $0, kind: .file, level: 3, isReworded: true) } + [FileHit(path: long, kind: .file, level: 3)]
        for found in [hits, hits.reversed()] {
            let sorted = FileMerge(found).sorted()
            #expect(sorted.count == 200 && sorted[0].path == long)
        }
        // 常打开的也不越过照原字对上的；级别不同的仍照级别。
        var opens = OpenCounts()
        opens.add(shots[7], id: "7", now: .now)
        let ranked = FileMerge([FileHit(path: shots[7], kind: .file, level: 3, isReworded: true, inode: 7), FileHit(path: shots[8], kind: .file, level: 3, isReworded: true), hits[250], FileHit(path: "/正文.md", kind: .file, level: 4)], opens: opens.ranks()).sorted()
        #expect(ranked.map(\.path) == [long, shots[7], shots[8], "/正文.md"])
        // 几路给的是同一个时，标记跟着级别好的那一路。
        for found in [[hits[0], FileHit(path: shots[0], kind: .file, level: 4)], [FileHit(path: shots[0], kind: .file, level: 4), hits[0]]] { #expect(FileMerge(found).sorted().map(\.isReworded) == [true]) }
        // 系统搜索那一路从头走一遍。
        bench.spotlight.set { $0.names = [(shots + [long]).map { file($0) }] }
        let answer = try await bench.search("截图")
        #expect(answer.items.count == 200 && answer.items.first?.id == long)
    }
    @Test func 看过两千个就停_最像的留得住() async throws {
        bench.spotlight.set { state in
            state.holdsNames = true
            state.names = (0..<4).map { batch in (0..<500).map { file("\(Self.home)/旧报价单\(batch)-\($0).pdf") } }
            state.names[3].append(file("\(Self.home)/报价单.pdf"))
        }
        let answer = try await bench.search("报价单")
        #expect(answer.isDone && answer.items.count == 200 && answer.last?.counts[.files] == SearchCount(value: 200, isExact: false) && answer.titles.first == "报价单.pdf" && bench.spotlight.get(\.ended) == 1)
    }

    /// 面板靠这份清单分清「挤到后面」和「没了」。
    @Test func 列出过的被挤出前200行_仍报有效_复核说得出没了() async throws {
        let old = "\(home)/旧报价单.pdf"
        bench.spotlight.set { $0.holdsNames = true; $0.names = [[file(old)]] }
        let answer = try await bench.start("报价单")
        #expect(await eventually { answer.items.map(\.id) == [old] && bench.spotlight.get { !$0.held.isEmpty } } && answer.last?.unlisted.isEmpty == true)
        let row = answer.items[0]
        bench.spotlight.release((0..<210).map { file("\(home)/报价单\($0).pdf") }); await answer.task?.value
        #expect(answer.isDone && answer.items.count == 200 && answer.last?.unlisted.count == 1 && answer.last?.unlisted.contains(old) == true)
        await #expect(throws: ActionError.failed(.file, "文件不在原处了")) { try await bench.act("open", on: row) }
    }
    @Test func 前两千条全被过滤_后面的仍找得到() async throws {
        bench.spotlight.set { state in
            state.names = (0..<5).map { batch in (0..<500).map { file("\(Self.home)/p\(batch)/node_modules/m\($0)/index.js") } } + [[file("\(Self.home)/甲/index.js")]]
        }
        for text in ["index", "甲/index"] {
            let answer = try await bench.search(text)
            #expect(answer.isDone && answer.items.map(\.id) == ["\(home)/甲/index.js"], "\(text)")
        }
    }

    // MARK: 不查找（FIL-02）

    @Test func 不查找对两路都生效_应用不列() async throws {
        try bench.addRoots()
        let id = bench.workID
        bench.settings.excludes.append(.suffix("tmp"))
        bench.settings.searchesContent = true
        bench.disk.put("\(home)/Library", .found(FileFacts(kind: .folder, isHidden: true)))
        let blocked = ["node_modules/报价.md", ".git/报价.md", "报价.tmp", "图.photoslibrary/报价.jpg"].map { "\(work)/\($0)" }
        bench.index.answer = { _ in IndexAnswer(hits: (blocked + ["\(Self.work)/报价索引.md"]).map { FileHit(path: $0, kind: .file, level: 1, root: id, inode: 1) }) }
        let found = blocked.map { file($0) } + [file("\(home)/Library/报价.md"), file("\(home)/报价.app", kind: .folder)]
        bench.spotlight.set { $0.names = [found + [file("\(Self.home)/报价名称.md")]]; $0.contents = [found + [file("\(Self.home)/报价正文.md")]] }
        #expect(try await Set(bench.search("报价").titles) == ["报价索引.md", "报价名称.md", "报价正文.md"])
    }
    @Test func 资源库里的云盘随隐藏标志不列_单独添加后找得到() async throws {
        let cloud = "\(home)/Library/Mobile Documents/com~apple~CloudDocs"
        bench.disk.put("\(home)/Library", .found(FileFacts(kind: .folder, isHidden: true)))
        bench.spotlight.set { $0.names = [[file("\(cloud)/报价.md")]] }
        #expect(try await bench.search("报价").items.isEmpty)
        bench.index.roots = [RootStatus(id: UUID(), title: "云盘", path: cloud, display: .current)]
        #expect(try await bench.search("报价").items.map(\.subtitle) == ["云盘"])
    }
    @Test func 只查个人目录与已添加的_套着的不重复给() async throws {
        try bench.addRoots()
        bench.index.roots.append(RootStatus(id: UUID(), title: "归档盘", symbol: "externaldrive", path: "/Volumes/归档盘", display: .current))
        _ = try await bench.search("报价")
        #expect(bench.spotlight.get { $0.searches.map(\.scopes) } == [[home, "/Volumes/归档盘"]])
    }

    // MARK: 查不了的时候（HST-05）

    @Test func 没有系统索引时名称结果还在_提示查不了正文_重试会再问() async throws {
        try bench.addRoots()
        let path = "\(work)/说明/付款方式.md", id = bench.workID
        bench.index.answer = { _ in IndexAnswer(hits: [FileHit(path: path, kind: .file, level: 0, root: id, inode: 1)]) }
        bench.settings.searchesContent = true
        bench.spotlight.set { $0.missing = nil }
        let answer = try await bench.search("付款方式")
        #expect(answer.titles == ["付款方式.md"] && answer.notices == ["现在查不了正文，文件名仍可搜索"] && answer.isDone && answer.items[0].subtitle == "工作目录 / 说明")
        #expect(bench.spotlight.get(\.searches).isEmpty && bench.disk.looked.isEmpty)   // 不拿列目录顶替
        bench.spotlight.set { $0.missing = []; $0.contents = [[file("\(Self.home)/条款.docx")]] }
        let again = try await bench.follow(answer.last?.notices.first?.button)
        #expect(again.titles == ["付款方式.md", "条款.docx"] && again.notices.isEmpty)
    }
    /// 只在个人目录没查到时说；限定在已添加的目录里、已添加的盖住了个人目录，都不必。
    @Test(arguments: [false, true]) func 系统搜索没开又没有结果_写明没查个人(_ searchesContent: Bool) async throws {
        try bench.addRoots()
        bench.settings.searchesContent = searchesContent
        let id = bench.workID, text = "没有结果\n查了：工作目录、合同\n没查：个人、隐藏文件夹、开发缓存"
        bench.spotlight.set { $0.missing = nil }
        let answer = try await bench.search("报价")
        #expect(answer.isDone && answer.items.isEmpty && answer.last?.emptyText == text)
        bench.spotlight.set { $0.missing = [Self.home] }   // 别的盘有系统索引，个人目录没有
        bench.index.roots.append(RootStatus(id: UUID(), title: "归档盘", path: "/Volumes/归档盘", display: .current))
        #expect(try await bench.search("报价").last?.emptyText == "没有结果\n查了：工作目录、合同、归档盘\n没查：个人、隐藏文件夹、开发缓存")
        bench.disk.folder(work)
        let inside = try await bench.start("报价", [FileToken.place(.init(root: id, path: "")).token])
        await inside.task?.value
        #expect(inside.isDone && inside.last?.emptyText == "没有结果\n查了：Work\n没查：隐藏文件夹、开发缓存")
        bench.index.roots.append(RootStatus(id: UUID(), title: "个人", path: home, display: .current))
        #expect(try await bench.search("报价").last?.emptyText?.contains("没查：隐藏文件夹") == true)
    }
    @Test func 查询出错_正文出提示_名称算失败_到手的都留着() async throws {
        bench.settings.searchesContent = true
        bench.spotlight.set { $0.names = [[file("\(Self.home)/报价.md")]]; $0.contents = [[file("\(Self.home)/条款.md")]]; $0.error = CocoaError(.featureUnsupported) }
        let answer = try await bench.search("报价")
        #expect(answer.notices == ["现在查不了正文，文件名仍可搜索"] && answer.titles == ["报价.md", "条款.md"] && answer.last?.failure == .failed(.file, "系统搜索出错了"))
    }
    @Test func 没装独立索引时只剩系统搜索() async throws {
        let bench = FilesBench(hasIndex: false)
        bench.spotlight.set { $0.names = [[file("\(Self.home)/报价.md")]] }
        #expect(try await bench.search("报价").titles == ["报价.md"])
        await #expect(throws: ActionError.missing("search.fileIndex")) { try await bench.bench.run("search.files.addFolder", from: .search) }
        #expect(bench.bench.router.availability(of: "search.files.pauseIndex", kind: .empty, from: .search) == .missing("search.fileIndex"))
        bench.spotlight.set { $0.missing = nil }
        let off = try await bench.search("报价")
        #expect(off.notices == ["系统搜索没开"] && off.last?.notices[0].button == nil)
    }

    // MARK: 目录离线、撤权、暂停（FIL-06）

    @Test func 查不了的目录_命中隐藏并说明_系统搜索给的也不列() async throws {
        try bench.addRoots(.denied)
        let id = bench.workID
        bench.index.answer = { _ in IndexAnswer(hidden: [id: .denied]) }
        bench.spotlight.set { $0.names = [[file("\(Self.work)/报价旧.md"), file("\(Self.contracts)/报价新.md")]] }
        let answer = try await bench.search("报价")
        #expect(answer.titles == ["报价新.md"] && answer.notices == ["工作目录无权访问"])   // 里面单独添加的「合同」照常
        #expect(answer.last?.notices[0].button?.title == "搜索范围…")
        bench.index.answer = { _ in IndexAnswer(hidden: [id: .offline]) }
        #expect(try await bench.search("报价").last?.notices.map(\.symbol) == ["externaldrive"])
        bench.index.answer = { _ in IndexAnswer(hidden: [id: .missing]) }
        #expect(try await bench.search("报价").notices == ["工作目录不见了"])
    }
    /// 静默撤权没有通知，查询开始时目录还显示正常，索引查到一半才发现。系统搜索给的先到、后到都不能留下。
    @Test(arguments: [true, false], [true, false]) func 查询途中才发现撤了权_系统搜索给的先到后到都剔除(_ isEarly: Bool, _ hasIndexHits: Bool) async throws {
        bench.settings.searchesContent = true
        try bench.addRoots()
        let gate = Gate(), id = bench.workID, index = bench.index
        index.gate = gate
        index.answer = { _ in
            index.roots[0].display = .denied
            return IndexAnswer(hidden: hasIndexHits ? [id: .denied] : [:])      // 索引里没有它的命中时不会单独说
        }
        let files = [file("\(Self.work)/报价旧.md"), file("\(Self.contracts)/报价新.md"), file("\(Self.home)/报价单.md")], paths = files.map(\.path)
        bench.spotlight.set { $0.holdsNames = true; $0.holdsContents = true; if isEarly { $0.names = [files] } }
        let answer = try await bench.start("报价")
        #expect(await eventually { gate.arrivals == 1 && bench.spotlight.get(\.held).count == 2 && (!isEarly || answer.items.count == 3) })
        gate.open()
        if isEarly { #expect(await eventually { Set(answer.items.map(\.id)) == Set(paths.dropFirst()) }) } else { #expect(await eventually { answer.batches.count > 0 && index.roots[0].display == .denied }) }
        bench.spotlight.release(isEarly ? [file("\(Self.work)/报价更旧.md")] : files)
        await answer.task?.value
        #expect(answer.isDone && Set(answer.items.map(\.id)) == Set(paths.dropFirst()) && answer.last?.unlisted.isEmpty == true)   // 里面单独添加的「合同」照留
        #expect(answer.notices == (hasIndexHits ? ["工作目录无权访问"] : []))
    }
    @Test func 查询途中权限给回来了_索引的命中照列() async throws {
        try bench.addRoots(.denied)
        let index = bench.index, id = bench.workID, path = "\(work)/报价.md"
        index.answer = { _ in index.roots[0].display = .current; return IndexAnswer(hits: [FileHit(path: path, kind: .file, level: 1, root: id, inode: 1)]) }
        #expect(try await bench.search("报价").items.map(\.id) == [path])
    }
    @Test func 限定在离线的目录里_不问别处_说清楚() async throws {
        try bench.addRoots()
        bench.index.roots[0] = RootStatus(id: bench.workID, title: "工作目录", display: .offline)
        let answer = try await bench.start("报价", [FileToken.place(.init(root: bench.workID, path: "甲")).token])
        await answer.task?.value
        #expect(answer.isDone && answer.last?.emptyText == "磁盘未连接" && bench.spotlight.get(\.searches).isEmpty)
    }
    @Test func 限定在外层_不查找的里面单独添加的_两路都列() async throws {
        try bench.addRoots()
        bench.disk.folder(Self.work); bench.spotlight.set { $0.missing = [] }
        let id = UUID(), inner = "\(work)/node_modules/包", work = bench.workID, paths = ["\(inner)/报价.md", "\(inner)/报价2.md"]
        bench.settings.roots.append(RootRecord(id: id, title: "包", path: inner, volume: "v", relative: "w/node_modules/包"))
        bench.index.roots.append(RootStatus(id: id, title: "包", path: inner, display: .current))
        bench.index.answer = { _ in IndexAnswer(hits: [FileHit(path: paths[0], kind: .file, level: 1, root: id, inode: 1)]) }
        bench.spotlight.set { $0.names = [[file(paths[1]), file("\(Self.work)/node_modules/报价3.md")]] }
        let answer = try await bench.start("报价", [FileToken.place(.init(root: work, path: "")).token])
        await answer.task?.value
        #expect(answer.items.map(\.id) == paths)
    }
    @Test func 暂停与没扫完的目录照常列出_暂停的能就地继续() async throws {
        try bench.addRoots(.paused)
        bench.settings.roots[0].isPaused = true; bench.settings.roots[1].isPaused = true
        let work = bench.workID, contracts = bench.contractsID
        bench.index.answer = { _ in IndexAnswer(hits: [FileHit(path: "\(Self.work)/报价.md", kind: .file, level: 1, root: work, inode: 1)], stale: [work], incomplete: [contracts]) }
        let answer = try await bench.search("报价")
        #expect(answer.titles == ["报价.md"] && answer.notices == ["工作目录已暂停，结果可能过期", "已收录 0 项，还没扫完"] && answer.last?.notices[1].button == nil)
        guard case .run(let run)? = answer.last?.notices[0].button?.effect else { Issue.record("没有按钮"); return }
        try await run()
        #expect(bench.settings.roots.map(\.isPaused) == [false, true] && bench.index.applied.last == bench.settings)
    }

    @Test func 索引停了的目录_不说还没扫描完_给去处理的入口() async throws {
        try bench.addRoots(.newer)
        let work = bench.workID
        bench.index.answer = { _ in IndexAnswer(stopped: [work]) }
        let answer = try await bench.search("报价")
        #expect(answer.notices == ["工作目录的索引停了，结果可能不全"] && answer.last?.notices[0].button?.title == "搜索范围…")
    }

    // MARK: 迟到与乱序（HST-04）

    @Test func 查询乱序_旧请求的批次不覆盖新结果() async throws {
        let gate = Gate()
        try bench.addRoots()
        bench.index.gate = gate
        bench.spotlight.set { $0.names = [[file("\(Self.home)/报价.md"), file("\(Self.home)/合同.md")]]; $0.holdsNames = true }
        let old = try await bench.start("报价")
        #expect(await eventually { old.titles == ["报价.md"] && gate.arrivals == 1 })
        let count = old.batches.count
        bench.spotlight.set { $0.holdsNames = false }
        let new = try await bench.start("合同")
        gate.open(); bench.spotlight.release([file("\(home)/报价二.md")])
        await old.task?.value; await new.task?.value
        #expect(new.titles == ["合同.md"] && new.isDone && old.batches.count == count && bench.bench.ledger.entries().isEmpty)
    }
    @Test(arguments: [false, true]) func 收起面板或关闭组件后_查询停下_账上为零(_ disabling: Bool) async throws {
        await #expect(processExitsWith: .success) { [disabling = disabling as Bool] in do { try await 文件检索().stops(disabling) } catch { Issue.record("\(error)") } }
    }
    private func stops(_ disabling: Bool) async throws {
        bench.settings.searchesContent = true
        bench.spotlight.set { $0.holdsNames = true; $0.holdsContents = true }
        bench.freeLater()
        let session = UUID(), answer = try await bench.start("报价", session: session)
        #expect(await eventually { bench.spotlight.get(\.held).count == 2 })
        let count = answer.batches.count, cost = Cost()
        if disabling { try await bench.bench.runtime.disable(["search.files"]) } else { try await bench.component().searchEnded(session) }
        await answer.task?.value
        let spent = cost.spent
        #expect(bench.spotlight.get(\.held).count == 2)   // 那两路还停着，没有等它们
        #expect(spent < .seconds(1), "花了 \(spent)")
        #expect(bench.spotlight.get(\.ended) == 2 && answer.batches.count == count && bench.bench.ledger.entries().isEmpty)
        #expect(disabling ? bench.index.shutdowns == 1 : bench.index.ended == 1)
    }
    @Test func 第一批全被过滤时不当成查完() async throws {
        bench.spotlight.set { $0.names = [[file("\(Self.home)/node_modules/报价.md")]]; $0.holdsNames = true }
        let answer = try await bench.start("报价")
        #expect(await eventually { bench.spotlight.get { !$0.held.isEmpty } })
        #expect(!answer.batches.map(\.isFinal).contains(true))
        bench.spotlight.release([file("\(home)/报价.md")])
        await answer.task?.value
        #expect(answer.isDone && answer.titles == ["报价.md"])
    }

    // MARK: 执行前复核（FIL-05）

    @Test(arguments: ["open", "preview", "reveal", "copyPath"]) func 文件不在了或换成了别的_报失效_这一行留着但不能再执行(_ action: String) async throws {
        for look in [FileLook.missing, .found(FileFacts(kind: .folder))] {
            let bench = FilesBench(), path = "\(home)/报价.md"
            bench.spotlight.set { $0.names = [[file(path), file("\(Self.home)/报价二.md")]] }
            bench.disk.put(path)
            let answer = try await bench.search("报价")
            bench.disk.put(path, look)
            await #expect(throws: ActionError.failed(.file, "文件不在原处了")) { try await bench.act(action, on: answer.items[0]) }
            #expect(bench.fakes.files.opened.isEmpty && bench.fakes.files.previewed.isEmpty && bench.fakes.files.revealed.isEmpty && bench.text.written.isEmpty)
            #expect(answer.titles == ["报价.md", "报价二.md"] && answer.isDone)   // 变灰由面板来做
        }
    }
    @Test(arguments: [RootStatus.Display.denied, .offline]) func 列出以后目录撤了权或断开_系统搜索给的也不能执行(_ display: RootStatus.Display) async throws {
        try bench.addRoots()
        let path = "\(work)/报价.md", inner = "\(contracts)/报价.md"
        bench.spotlight.set { $0.names = [[file(path), file(inner)]] }
        bench.disk.put(path); bench.disk.put(inner)
        let answer = try await bench.search("报价"), item = try #require(answer.items.first { $0.id == path }), other = try #require(answer.items.first { $0.id == inner })
        bench.index.roots[0].display = display
        let looked = bench.disk.looked.count
        for action in ["open", "preview", "reveal", "copyPath"] {
            await #expect(throws: ActionError.failed(.file, "文件不在原处了")) { try await bench.act(action, on: item) }
        }
        #expect(bench.fakes.files.opened.isEmpty && bench.fakes.files.previewed.isEmpty && bench.fakes.files.revealed.isEmpty && bench.text.written.isEmpty)
        #expect(bench.disk.looked.count == looked)   // 撤了权就不再碰它
        try await bench.act("open", on: other)   // 里面单独添加的照常
        #expect(bench.fakes.files.opened == [URL(filePath: inner)])
    }
    @Test func 只读的几个动作都作用在这条路径上() async throws {
        let path = "\(home)/报价.pdf", url = URL(filePath: path)
        bench.spotlight.set { $0.names = [[file(path)]] }
        bench.disk.put(path)
        let item = try await bench.search("报价").items[0]
        for id in ["open", "preview", "reveal", "copyPath"] { try await bench.act(id, on: item) }
        #expect(bench.fakes.files.opened == [url] && bench.fakes.files.previewed == [url] && bench.fakes.files.revealed == [[url]] && bench.text.written == [path])
        #expect(item.quickLook?.path == path)
        bench.fakes.files.error = .failed(.file, "打不开")
        await #expect(throws: ActionError.failed(.file, "打不开")) { try await bench.act("open", on: item) }
        for look in [FileLook.found(FileFacts(kind: .file, isReadable: false)), .unknown] {   // 后一种是所在目录没有权限
            bench.disk.put(path, look)
            await #expect(throws: ActionError.failed(.file, "没有权限打开这个文件")) { try await bench.act("open", on: item) }
        }
        let symbols = item.actions.map(\.symbol) + FilesComponent.manifest.actions.map(\.symbol) + ["doc", "folder", "externaldrive", "magnifyingglass", "xmark"]
        #expect(symbols.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil } == [])
    }

    // MARK: 只写了目录、换个目录（FIL-03、FIL-05）

    @Test func 只有目录线索时列出目录本身_能限定到其中一个() async throws {
        try bench.addRoots()
        let folder = "\(contracts)/旧合同"
        bench.spotlight.set { $0.names = [[file(folder, kind: .folder), file("\(Self.home)/合同.md"), file("\(Self.home)/合同.rtfd", kind: .folder)]] }
        let answer = try await bench.search("合同/")
        #expect(answer.titles == ["旧合同"] && answer.last?.status == "接着输入文件名" && answer.last?.controls.isEmpty == true)
        #expect(bench.spotlight.get(\.searches).last?.onlyFolders == true && bench.index.queries.last == FileQuery(words: ["合同"], onlyFolders: true))
        let enter = try #require(answer.items[0].actions.first { $0.title == "进入" }), next = try #require(bench.rewrite(enter))
        #expect(next.text == "" && next.tokens.map(\.title) == ["旧合同"] && next.tokens.map(\.value) == ["at:\(folder)"])

        bench.disk.folder(folder); bench.disk.put("\(folder)/报价.md")   // 只有这个标签时列它里面的
        #expect(try await bench.follow(enter).items.map(\.id) == ["\(folder)/报价.md"])
        bench.spotlight.set { $0.names = [[file("\(folder)/报价.md"), file("\(folder)"), file("\(Self.contracts)/报价.md")]] }
        let inside = try await bench.start("报价", next.tokens)
        await inside.task?.value
        #expect(inside.items.map(\.id) == ["\(folder)/报价.md"] && bench.spotlight.get(\.searches).last?.scopes == [folder])
    }
    @Test func 系统没登记的后缀也按种类找得到() async throws {
        let paths = ["main.go", "main.mkv", "main.rar", "main.txt", "main.没有这种"].map { Self.work + "/" + $0 }
        bench.spotlight.set { $0.names = [paths.map { file($0) }] }
        for (type, name) in [("代码", "main.go"), ("影片", "main.mkv"), ("压缩包", "main.rar")] {
            let titles = try await bench.search("种类:\(type) main").titles
            #expect(titles == [name], "\(type)")
        }
    }
    @Test func 没有结果_写明查了哪里_清除筛选或换个目录接着找() async throws {
        try bench.addRoots()
        let plain = try await bench.search("没有的")
        #expect(plain.last?.emptyActions.map(\.title) == ["换个目录…", "看不查找的规则"] && plain.last?.emptyText == "没有结果\n查了：工作目录、合同、个人\n没查：隐藏文件夹、开发缓存")
        guard case .run(let open)? = plain.last?.emptyActions[1].effect else { Issue.record("没有按钮"); return }
        try await open()
        #expect(bench.fakes.reveal.targets == [.feature("search", anchor: "excludes")])
        let empty = try await bench.search("合同/报价单 ext:pdf -草稿")
        #expect(empty.isDone && empty.items.isEmpty && empty.last?.emptyActions.map(\.title) == ["清除筛选", "换个目录…", "看不查找的规则"] && empty.last?.controls.isEmpty == true)
        let cleared = try #require(bench.rewrite(empty.last?.emptyActions[0]))
        #expect(cleared.text == "报价单" && cleared.tokens.isEmpty)

        let choosing = try #require(bench.rewrite(empty.last?.emptyActions[1]))
        #expect(choosing.text == "" && choosing.tokens.map(\.title) == ["选目录", "PDF"])
        let list = try await bench.follow(empty.last?.emptyActions[1])
        #expect(list.titles == ["工作目录", "合同"] && list.items.map(\.subtitle) == ["个人", "个人 / Work"] && list.items[0].actions.first?.title == "只在这里搜索" && list.last?.controls.isEmpty == true)
        let back = try #require(bench.rewrite(list.items[0].actions.first))   // 原来的词、排除与后缀都放回来，目录换成选的这个
        #expect(back.text == "报价单 -草稿" && back.tokens.map(\.title) == ["Work", "PDF"] && back.tokens[0].value == "at:\(work)")

        bench.spotlight.set { $0.names = [[file("\(Self.home)/工作旧", kind: .folder), file(Self.work, kind: .folder)]] }
        let typed = try await bench.start("工作", choosing.tokens)
        await typed.task?.value
        #expect(typed.titles == ["工作目录", "工作旧"] && bench.rewrite(typed.items[1].actions.first)?.tokens.first?.value == "at:\(home)/工作旧")
    }
    @Test func 不回应空输入_单个字母不问系统_排除词不当成列出全部() async throws {
        try bench.addRoots()
        for text in ["", "  ", "-草稿"] { let answer = try await bench.start(text); #expect(answer.isDone && answer.items.isEmpty && answer.task == nil) }
        #expect(bench.index.queries.isEmpty)
        _ = try await bench.search("a")
        #expect(bench.index.queries.count == 1 && bench.spotlight.get { $0.searches.isEmpty && $0.probes.isEmpty })
        _ = try await bench.search("报")
        #expect(bench.spotlight.get(\.searches).count == 1)
    }

    // MARK: 动作与后台状态

    @Test func 有目录才在启动后恢复_核对时把设置交给索引() async throws {
        #expect(!FilesComponent.wantsResume(ResumeProbe(preferences: bench.preferences) { _ in nil }))
        try bench.addRoots()
        bench.settings.roots[0].isPaused = true; bench.settings.roots[1].isPaused = true
        #expect(FilesComponent.wantsResume(ResumeProbe(preferences: bench.preferences) { _ in nil }))
        #expect(bench.bench.instance(FilesComponent.self) == nil)
        _ = try await bench.component()
        #expect(bench.index.applied == [bench.settings] && bench.index.queries.isEmpty && bench.spotlight.get(\.probes).isEmpty)
    }
    @Test func 暂停与继续作用于全部目录_已是那个状态时不可用() async throws {
        let router = bench.bench.router
        func reason(_ id: ActionID) -> ActionError? { router.availability(of: id, kind: .empty, from: .search) }
        #expect(reason("search.files.pauseIndex") == .stale)   // 没有实例，也就没有目录
        try bench.addRoots()
        _ = try await bench.component()
        #expect(reason("search.files.pauseIndex") == nil && reason("search.files.resumeIndex") == .stale)
        try await bench.bench.run("search.files.pauseIndex", from: .search)
        #expect(bench.settings.roots.allSatisfy(\.isPaused) && bench.index.applied.last == bench.settings && reason("search.files.pauseIndex") == .stale)
        try await bench.bench.run("search.files.resumeIndex", from: .search)
        #expect(bench.settings.roots.map(\.isPaused) == [false, false])
        try await bench.bench.run("search.files.refresh", from: .settings, input: .text("\(bench.workID)"))
        try await bench.bench.run("search.files.rebuild", from: .settings, input: .text("\(bench.contractsID)"))
        #expect(bench.index.refreshed == [bench.workID] && bench.index.rebuilt == [bench.contractsID])
        await #expect(throws: ActionError.stale) { try await bench.bench.run("search.files.refresh", from: .settings, input: .text("\(UUID())")) }
    }
    @Test func 清除目录索引先问_取消什么都不动() async throws {
        try bench.addRoots()
        bench.index.roots[0].bytes = 17_000_000; bench.index.roots[1].bytes = 1_000_000
        let component = try await bench.component(), call = Invocation(action: "search.files.clearIndex", source: .settings)
        await #expect(throws: ActionError.cancelled) { try await component.perform(call) }
        let question = try #require(bench.fakes.prompts.asked.first)
        #expect(question.title == "清除目录索引？" && question.detail == "释放 18 MB。下次搜索要重新扫描 2 个目录，文件不受影响。" && question.buttons.map(\.title) == ["取消", "清除"])
        #expect(bench.index.cleared == 0 && FilesComponent.manifest.data.first?.clear == "search.files.clearIndex")
        bench.fakes.prompts.answer = { _ in Answer(button: "clear") }
        _ = try await component.perform(call)
        #expect(bench.index.cleared == 1 && bench.settings.roots.count == 2)
    }
    @Test func 后台状态照目录此刻的样子_变了才通知() async throws {
        try bench.addRoots()
        let component = try await bench.component()
        var sent = 0
        let watching = bench.bench.router.changes.observe { sent += 1 }
        defer { watching.cancel() }
        func show(_ a: RootStatus.Display, _ b: RootStatus.Display, count: Int = 0, total: Int? = nil) -> [Activity] {
            bench.index.roots = [RootStatus(id: bench.workID, title: "工作目录", path: work, display: a, count: count, total: total, isWatched: a == .current),
                                 RootStatus(id: bench.contractsID, title: "合同", path: contracts, display: b, isWatched: b == .current)]
            return component.activities
        }
        #expect(show(.current, .current).map(\.detail) == ["2 个目录"] && component.activities[0].state == .listening && component.activities[0].control == nil)
        let count = sent
        _ = show(.current, .current)
        #expect(sent == count)
        let scan = show(.rebuilding, .current, count: 21400, total: 42800)
        #expect(scan.map(\.detail) == ["工作目录　21,400 项"] && scan[0].fraction == 0.5 && scan[0].control == "search.files.pauseIndex" && sent > count)
        #expect(show(.scanning, .current, count: 5)[0].fraction == nil)
        #expect(show(.deferred(.memory), .current).map(\.state) == [.deferred(.memory)])
        #expect(show(.paused, .paused).map(\.state) == [.paused] && component.activities[0].control == "search.files.resumeIndex")
        #expect(show(.paused, .current).map(\.state) == [.listening])
        #expect(show(.offline, .unreadable).map(\.state) == [.attention("磁盘未连接"), .attention("有文件夹读不了")])
    }
}
