import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing
import ToolkitTestSupport

/// 系统搜索关着时怎么上手（规格 search-extras 第 1 节）。磁盘、索引、系统搜索都是替身。
@MainActor @Suite struct 选目录上手 {
    private let bench = FilesBench()
    private static let home = FilesBench.home, cloud = home + "/Library/Mobile Documents/com~apple~CloudDocs", drive = "/Volumes/归档盘"
    private static let clouds = ReadyPlaces.cloudStorage, one = clouds + "/Dropbox", two = clouds + "/OneDrive-Personal"
    private static let guarded = ["Desktop", "Documents", "Downloads"].map { "\(home)/\($0)" }
    private var disk: FakeDisk { bench.disk }

    /// 像面板那样打开：先前没有实例的，这时才建。
    private func open(_ text: String = "", session: UUID = UUID()) -> FilesBench.Answer {
        let answer = FilesBench.Answer()
        answer.task = bench.bench.router.search("files", SearchRequest(session: session, text: text)) { answer.batches.append($0) }
        return answer
    }
    private func close(_ session: UUID) { bench.bench.router.searchEnded(session) }
    private func options(_ answer: FilesBench.Answer) -> [SearchControl] { answer.last?.notices.first?.options ?? [] }
    private func run(_ action: SearchResult.Action?) async throws { guard case .run(let body)? = action?.effect else { throw ActionError.notAccepted }; try await body() }
    private func reason(_ action: SearchResult.Action?) async -> String? {
        do { try await run(action); return nil } catch { if case .failed(_, let text)? = error as? ActionError { return text }; return "\(error)" }
    }

    // MARK: 刚打开

    @Test func 第一次先给空的_问到关着才出卡_点开始前什么也没列过() async throws {
        bench.spotlight.set { $0.missing = nil }; disk.lead(Self.cloud); disk.mount(Self.drive)
        let answer = open("  "); #expect(answer.batches.count == 1 && answer.last?.isFinal == false && answer.notices.isEmpty)
        await answer.task?.value
        #expect(answer.batches.count == 2 && answer.isDone && answer.items.isEmpty && answer.last?.emptyText == nil && answer.last?.controls.isEmpty == true && answer.last?.status == nil)
        #expect(options(answer).map(\.title) == ["整个个人文件夹", "iCloud 云盘", "归档盘"] && options(answer).map(\.isOn) == [true, false, false])
        #expect(bench.spotlight.get(\.probes) == [Self.home] && bench.spotlight.get(\.searches).isEmpty)
        #expect(disk.opened.isEmpty && disk.listed == [Self.clouds] && disk.looked.isEmpty && bench.index.applied.isEmpty && bench.index.queries.isEmpty && bench.index.located.isEmpty)
    }
    @Test func 以后先照上次的画_每次重问_先关后开就撤掉_再打开时没有() async throws {
        bench.spotlight.set { $0.missing = nil }; let sessions = (0..<4).map { _ in UUID() }
        await open(session: sessions[0]).task?.value; close(sessions[0])
        let again = open(session: sessions[1]); #expect(again.batches.count == 1 && again.isDone && again.notices.count == 1)
        await again.task?.value; #expect(again.batches.count == 1 && bench.spotlight.get(\.probes).count == 2); close(sessions[1])   // 没变就不再推一遍
        bench.spotlight.set { $0.missing = [] }
        let on = open(session: sessions[2]); #expect(on.notices.count == 1); await on.task?.value; #expect(on.isDone && on.notices.isEmpty); close(sessions[2])
        let gone = open(session: sessions[3]); #expect(gone.batches.count == 1 && gone.isDone && gone.notices.isEmpty)
        bench.spotlight.set { $0.missing = nil }; await gone.task?.value
        // 刚打开问到的不当成查询用的：打了字照样再问。
        let typed = open("报价", session: sessions[3]); await typed.task?.value; #expect(typed.last?.notices.map(\.id) == ["setup"])
    }
    @Test(arguments: [true, false]) func 加过目录或点过不用的_当场答空_也不问系统(hasRoot: Bool) throws {
        var old = FilesSettings(); if hasRoot { old.roots = [RootRecord(title: "工作", path: FilesBench.work, volume: "v", relative: "w")] } else { old.hasDeclinedFolders = true }
        try bench.preferences.save(old); bench.spotlight.set { $0.missing = nil }
        let answer = open(); #expect(answer.batches.count == 1 && answer.isDone && answer.notices.isEmpty && answer.task == nil && bench.spotlight.get(\.probes).isEmpty && bench.index.applied.isEmpty)
    }
    @Test func 没有独立索引时不请人选目录() {
        let bare = FilesBench(hasIndex: false), answer = FilesBench.Answer(); bare.spotlight.set { $0.missing = nil }
        answer.task = bare.bench.router.search("files", SearchRequest(session: UUID(), text: "")) { answer.batches.append($0) }
        #expect(answer.task == nil && answer.isDone && answer.notices.isEmpty)
    }
    @Test func 有块盘不答复时先画别的_答了再补() async throws {
        bench.spotlight.set { $0.missing = nil }; disk.lead(Self.cloud); disk.mount(Self.drive); disk.stick("/Volumes"); defer { disk.unstick() }
        let answer = open(); #expect(await eventually { answer.isDone } && options(answer).map(\.title) == ["整个个人文件夹", "iCloud 云盘"])
        disk.unstick(); #expect(await eventually { options(answer).map(\.title) == ["整个个人文件夹", "iCloud 云盘", "归档盘"] })
    }
    @Test func 网盘排在云盘与外接盘之间_照名称排_默认不勾_点开始前一个也不碰() async throws {
        bench.spotlight.set { $0.missing = nil }; disk.lead(Self.cloud); disk.mount(Self.drive)
        for path in [Self.two, Self.one, Self.clouds + "/.DS_Store"] { disk.folder(path) }
        disk.stick("→" + Self.one, "→" + Self.two); defer { disk.unstick() }   // 看它们指向哪里也算碰
        let session = UUID(), answer = open(session: session); await answer.task?.value
        #expect(options(answer).map(\.title) == ["整个个人文件夹", "iCloud 云盘", "Dropbox", "OneDrive-Personal", "归档盘"] && options(answer).map(\.isOn) == [true, false, false, false, false])
        options(answer)[3].toggle(); let picked = open(session: session); await picked.task?.value
        #expect(options(picked).map(\.isOn) == [true, false, false, true, false])
        #expect(Set(disk.listed) == [Self.clouds] && disk.opened.isEmpty && disk.looked.isEmpty && disk.asked.isEmpty && disk.stuckCalls == 0 && bench.index.located.isEmpty)
        // 点了才打开，只打开勾了的；全部答完一起加。
        try await run(picked.last?.notices.first?.button)
        #expect(disk.opened == Self.guarded + [Self.two] && bench.index.located == [Self.home, Self.two] && bench.settings.roots.map(\.title) == ["个人", "OneDrive-Personal"] && bench.settings.roots.map(\.path) == [Self.home, Self.two])
        #expect(Set(disk.listed) == [Self.clouds] && !disk.looked.contains { $0.hasPrefix(Self.clouds) } && disk.stuckCalls == 0)
    }
    @Test(arguments: [FolderLook?.none, .missing, .denied, .offline]) func 网盘文件夹没有_只有点开头的_读不了_都与没装一样(_ look: FolderLook?) async throws {
        bench.spotlight.set { $0.missing = nil }; disk.lead(Self.cloud); disk.mount(Self.drive)
        if let look { disk.folder(Self.one); disk.open(Self.clouds, look) } else { disk.put(Self.clouds + "/.DS_Store") }
        let answer = open(); await answer.task?.value
        #expect(answer.isDone && answer.batches.count == 2 && answer.last?.notices.count == 1 && options(answer).map(\.title) == ["整个个人文件夹", "iCloud 云盘", "归档盘"])
    }
    @Test func 网盘那一层不答复时先画别的_答了再补() async throws {
        bench.spotlight.set { $0.missing = nil }; disk.mount(Self.drive); disk.folder(Self.one); disk.stick(Self.clouds); defer { disk.unstick() }
        let answer = open(); #expect(await eventually { answer.isDone } && options(answer).map(\.title) == ["整个个人文件夹", "归档盘"] && disk.stuckCalls == 1)
        disk.unstick(); #expect(await eventually { options(answer).map(\.title) == ["整个个人文件夹", "Dropbox", "归档盘"] })
    }
    @Test func 取消整个个人文件夹_多出三处_收起后还记得() async throws {
        bench.spotlight.set { $0.missing = nil }; disk.lead(Self.cloud); let sessions = [UUID(), UUID()]
        await open(session: sessions[0]).task?.value
        for index in [0, 4] { options(open(session: sessions[0]))[index].toggle() }
        close(sessions[0]); let answer = open(session: sessions[1])
        #expect(options(answer).map(\.title) == ["整个个人文件夹", "桌面", "文稿", "下载", "iCloud 云盘"] && options(answer).map(\.isOn) == [false, true, true, true, true])
        #expect(bench.settings == FilesSettings())   // 不写进偏好
        try await run(answer.last?.notices.first?.button)
        #expect(bench.settings.roots.map(\.title) == ["桌面", "文稿", "下载", "iCloud 云盘"] && disk.opened == Self.guarded + [Self.cloud])
    }

    // MARK: 开始

    @Test func 系统问完才一起加_再按不重复_答不允许的照样加_换过的词当场重查() async throws {
        bench.spotlight.set { $0.missing = nil }; let session = UUID(), answer = open(session: session); await answer.task?.value
        let start = try #require(answer.last?.notices.first?.button)
        disk.open(Self.guarded[0], .denied); disk.stick(Self.guarded[1]); defer { disk.unstick() }
        async let first = reason(start)
        #expect(await eventually { disk.stuckCalls == 1 }); async let second = reason(start)
        let typed = open("报价", session: session); await typed.task?.value; #expect(typed.last?.notices.map(\.id) == ["setup"] && bench.settings.roots.isEmpty)
        bench.index.answer = { _ in IndexAnswer(hits: [FileHit(path: "\(Self.home)/Desktop/报价.md", kind: .file, level: 0)]) }
        bench.index.roots = [RootStatus(id: UUID(), title: "个人", path: Self.home, display: .scanning)]
        disk.unstick()
        let answers = await (first, second); #expect(answers.0 == nil && answers.1 == nil)   // 后一次不报错，也不重复做
        #expect(disk.opened == Self.guarded && bench.settings.roots.map(\.title) == ["个人"] && bench.settings.roots.map(\.path) == [Self.home] && bench.index.located == [Self.home])
        #expect(await eventually { typed.titles == ["报价.md"] && typed.isDone && typed.notices.isEmpty })
    }
    @Test func 收起以后照样加完_再打开没有卡() async throws {
        bench.spotlight.set { $0.missing = nil }; let session = UUID(), answer = open(session: session); await answer.task?.value
        let start = answer.last?.notices.first?.button
        disk.stick(Self.guarded[0]); defer { disk.unstick() }
        async let done = reason(start); #expect(await eventually { disk.stuckCalls == 1 }); close(session); disk.unstick()
        #expect(await done == nil && bench.settings.roots.map(\.title) == ["个人"]); let again = open(); #expect(again.isDone && again.notices.isEmpty)
    }
    /// `asks`：从卡上「开始」，不然是就地「添加目录…」；`isWhole`：经运行时停用，不然只叫组件收尾。
    @Test(arguments: [(true, false), (true, true), (false, true)]) func 系统还在问时停用_剩下的不再问_一个也不加(asks: Bool, isWhole: Bool) async throws {
        bench.spotlight.set { $0.missing = nil }; if !asks { bench.settings.hasDeclinedFolders = true; bench.fakes.files.onPick = { _ in URL(filePath: Self.home) } }
        let answer = open(asks ? "" : "报价"); await answer.task?.value
        let action = try #require(asks ? answer.last?.notices.first?.button : answer.last?.emptyActions.last), component = try #require(bench.bench.instance(FilesComponent.self))
        disk.stick(Self.guarded[0]); defer { disk.unstick() }
        async let done = reason(action); #expect(await eventually { disk.stuckCalls == 1 })
        if isWhole { try await bench.bench.runtime.disable(["search.files"]) } else { try await component.shutdown() }
        disk.unstick(); _ = await done
        #expect(disk.opened == [Self.guarded[0]] && bench.settings.roots.isEmpty && bench.index.located.isEmpty)
    }
    @Test func 停在不答复的盘上时_取消它再按开始_别的照加() async throws {
        bench.spotlight.set { $0.missing = nil }; disk.mount(Self.drive); disk.stick(Self.drive); defer { disk.unstick() }
        let session = UUID(); await open(session: session).task?.value
        options(open(session: session)).last?.toggle(); let both = open(session: session).last?.notices.first?.button
        async let first = reason(both); #expect(await eventually { disk.stuckCalls == 1 } && bench.settings.roots.isEmpty)
        options(open(session: session)).last?.toggle(); let answer = open(session: session)
        disk.stick(Self.guarded[0]); async let second = reason(answer.last?.notices.first?.button)
        let isRedone = await eventually { disk.stuckCalls == 2 }; #expect(isRedone); disk.unstick(Self.guarded[0])
        if !isRedone { disk.unstick() }   // 不然下面等不到头
        // 换掉的那次不报错，等到后一次做完才返回；那块盘还停着。
        let answers = await (first, second); #expect(answers.0 == nil && answers.1 == nil && bench.settings.roots.map(\.title) == ["个人"] && bench.index.located == [Self.home])
        #expect(answer.isDone && answer.notices.isEmpty)
        disk.unstick(); try await Task.sleep(for: .milliseconds(100)); #expect(bench.settings.roots.map(\.title) == ["个人"])
    }
    @Test func 一处加不上_别的照加_说是哪一处() async throws {
        bench.spotlight.set { $0.missing = nil }; disk.mount(Self.drive); bench.index.lost = [Self.drive]
        let session = UUID(); await open(session: session).task?.value
        options(open(session: session)).last?.toggle(); let answer = open(session: session)
        #expect(await reason(answer.last?.notices.first?.button) == "「归档盘」读不了" && bench.settings.roots.map(\.title) == ["个人"] && disk.opened == Self.guarded + [Self.drive])
        #expect(await eventually { answer.isDone && answer.notices.isEmpty })
    }
    @Test func 一个也没勾_开始不做什么() async throws {
        bench.spotlight.set { $0.missing = nil }; let session = UUID(); await open(session: session).task?.value
        for index in 0..<4 { options(open(session: session))[index].toggle() }
        #expect(await reason(open(session: session).last?.notices.first?.button) == nil && bench.settings.roots.isEmpty && disk.opened.isEmpty)
    }

    // MARK: 以后再加

    @Test func 没有结果时就地添加目录_照原词当场出结果() async throws {
        bench.spotlight.set { $0.missing = nil }; bench.settings.hasDeclinedFolders = true
        let answer = try await bench.search("报价"); #expect(answer.last?.emptyActions.map(\.title) == ["换个目录…", "添加目录…"])
        let add = try #require(answer.last?.emptyActions.last); #expect(add.opensWindow && add.staysOpen && add.asksSystem && add.failureTitle == "没有添加")
        await #expect(throws: ActionError.cancelled) { try await run(add) }; #expect(bench.settings.roots.isEmpty && disk.opened.isEmpty)
        bench.fakes.files.onPick = { _ in URL(filePath: Self.guarded[1]) }
        bench.index.answer = { _ in IndexAnswer(hits: [FileHit(path: "\(Self.home)/Documents/报价.md", kind: .file, level: 0)]) }
        bench.index.roots = [RootStatus(id: UUID(), title: "文稿", path: Self.guarded[1], display: .scanning)]
        try await run(add)
        #expect(bench.settings.roots.map(\.title) == ["文稿"] && disk.opened == [Self.guarded[1]] && bench.fakes.files.picks.last?.message == "会收录 Spotlight 里排除的位置")
        #expect(await eventually { answer.titles == ["报价.md"] && answer.isDone })
    }
    @Test func 不在已加目录里的也能添加_被不查找挡下的没有_加完就撤下() async throws {
        try bench.addRoots(); let outside = Self.home + "/别处/合同", hidden = Self.home + "/.藏着/合同", inside = FilesBench.work + "/普通/合同"
        for path in [outside, hidden, inside] { disk.folder(path) }
        bench.spotlight.set { $0.names = [[file(outside, kind: .folder), file(inside, kind: .folder), file(Self.home + "/别处/合同.md")]] }
        let answer = try await bench.search("合同")
        func add(_ path: String) -> SearchResult.Action? { answer.items.first { $0.id == path }?.actions.first { $0.id == "addFolder" } }
        #expect(add(outside)?.asksSystem == true && answer.items.contains { $0.id == inside } && add(inside) == nil && add(Self.home + "/别处/合同.md") == nil)
        guard case .change(let body)? = add(outside)?.effect else { Issue.record("没有添加到搜索目录"); return }
        let done = try await body(); #expect(done.text == "已添加到搜索目录" && bench.settings.roots.last?.path == outside && disk.opened == [outside] && add(outside) == nil)
        try await done.undo?(); #expect(bench.settings.roots.map(\.path) == [FilesBench.work, FilesBench.contracts])
        // 浏览时：上级被「不查找」挡下的不给，别的给。
        for (folder, canAdd) in [(Self.home + "/别处", true), (Self.home + "/.藏着", false), (FilesBench.work + "/普通", false)] {
            let here = try await bench.search("\(folder)/"); #expect(here.items.first { $0.title == "合同" }?.actions.contains { $0.id == "addFolder" } == canAdd, "\(folder)")
        }
    }
    @Test func 上级带隐藏标志的没有添加_外接盘不算() async throws {
        bench.settings.hasDeclinedFolders = true
        let library = Self.home + "/Library"; for path in [library, "/Volumes"] { disk.put(path, .found(FileFacts(kind: .folder, isHidden: true))) }
        for path in [library + "/某某", library + "/某某/深处", Self.drive, Self.drive + "/某某"] { disk.folder(path) }
        func canAdd(_ text: String, _ path: String) async throws -> Bool? { try await bench.search(text).items.first { $0.id == path }.map { $0.actions.contains { $0.id == "addFolder" } } }
        #expect(try await canAdd(library + "/", library + "/某某") == false)
        #expect(try await canAdd(library + "/某某/", library + "/某某/深处") == false)
        #expect(try await canAdd(Self.drive + "/", Self.drive + "/某某") == true)
        // 写了字，更深处的也一样。
        bench.spotlight.set { $0.names = [[file(library + "/某某/深处", kind: .folder)]] }
        #expect(try await canAdd(library + "/深处", library + "/某某/深处") == false)
        // 关掉「隐藏文件夹」这条规则就给。
        bench.settings.excludes.removeAll { $0 == .hidden }
        #expect(try await canAdd(library + "/", library + "/某某") == true)
    }
    @Test func 个人文件夹已加_里面略过的build仍能添加_普通文件夹没有() async throws {
        let id = UUID(), work = Self.home + "/项目"
        bench.settings.roots = [RootRecord(id: id, title: "个人", path: Self.home, volume: "v", relative: "h")]
        bench.index.roots = [RootStatus(id: id, title: "个人", path: Self.home, display: .current)]
        disk.folder(work); disk.put(work + "/setup.py"); disk.folder(work + "/build"); disk.folder(work + "/普通")
        let answer = try await bench.search("\(work)/")
        func canAdd(_ name: String) -> Bool? { answer.items.first { $0.title == name }.map { $0.actions.contains { $0.id == "addFolder" } } }
        #expect(canAdd("build") == true && canAdd("普通") == false)
    }
}
