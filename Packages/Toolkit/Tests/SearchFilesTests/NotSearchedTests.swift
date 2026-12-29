import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing
import ToolkitTestSupport

/// 找不到时怎么说（规格 search-extras 第 6 节）。
@MainActor @Suite struct 没查的地方 {
    private let bench = FilesBench()
    private static let home = FilesBench.home, cloud = FolderNames.cloud, drive = "/Volumes/归档盘"
    private static let clouds = ReadyPlaces.cloudStorage, one = clouds + "/Dropbox", two = clouds + "/OneDrive-Personal"
    private var disk: FakeDisk { bench.disk }
    private func lines(_ answer: FilesBench.Answer) -> [String] { answer.last?.emptyText?.split(separator: "\n").map(String.init) ?? [] }
    private func buttons(_ answer: FilesBench.Answer) -> [String] { answer.last?.emptyActions.map(\.title) ?? [] }
    /// 系统搜索关着，加过「工作目录」与「合同」。
    private func turnOff() throws { try bench.addRoots(); bench.spotlight.set { $0.missing = nil } }
    private func add(_ path: String, _ title: String) {
        let id = UUID()
        bench.settings.roots.append(RootRecord(id: id, title: title, path: path, volume: "v", relative: title)); bench.index.roots.append(RootStatus(id: id, title: title, path: path, display: .current))
    }

    // MARK: 有的地方没查

    @Test func 个人_云盘_盘名在前_至多三处_其余写等() async throws {
        try turnOff(); disk.lead(Self.cloud); disk.mount(Self.drive)
        let answer = try await bench.search("报价单", only: .files)
        #expect(answer.isDone && lines(answer) == ["没有结果", "查了：工作目录、合同", "没查：个人、iCloud 云盘、归档盘等"] && buttons(answer) == ["换个目录…", "添加目录…"])
    }
    @Test func 个人文件夹查过_云盘与盘照样写_规则让出来_都没有时才给规则() async throws {
        disk.lead(Self.cloud); disk.mount(Self.drive)
        let answer = try await bench.search("报价单")
        #expect(lines(answer) == ["没有结果", "查了：个人", "没查：iCloud 云盘、归档盘、隐藏文件夹等"] && buttons(answer) == ["换个目录…", "添加目录…"])
        bench.settings.excludes.removeAll { $0 == .hidden }   // 资源库跟着个人文件夹一起查
        #expect(try await lines(bench.search("报价单")).last == "没查：归档盘、开发缓存")
        disk.mount(); let none = try await bench.search("报价单")
        #expect(lines(none).last == "没查：开发缓存" && buttons(none) == ["换个目录…", "看不查找的规则"])
    }
    @Test func 加过的不算没查_只加了盘里的一个文件夹还算_个人文件夹带不上云盘() async throws {
        try turnOff(); disk.lead(Self.cloud); disk.mount(Self.drive); add(Self.home, "个人")
        #expect(try await lines(bench.search("报价单")) == ["没有结果", "查了：工作目录、合同、个人", "没查：iCloud 云盘、归档盘、隐藏文件夹等"])
        add(Self.cloud, "iCloud 云盘"); add(Self.drive + "/项目", "项目")
        #expect(try await lines(bench.search("报价单")).last == "没查：归档盘、隐藏文件夹、开发缓存")
        add(Self.drive, "归档盘"); let all = try await bench.search("报价单")
        #expect(lines(all).last == "没查：隐藏文件夹、开发缓存" && buttons(all) == ["换个目录…", "看不查找的规则"])
    }
    @Test func 没加的网盘排在云盘后面_加了就不写() async throws {
        disk.folder(Self.two); disk.folder(Self.one); disk.mount(Self.drive)
        #expect(try await lines(bench.search("报价单")).last == "没查：Dropbox、OneDrive-Personal、归档盘等")
        disk.lead(Self.cloud); #expect(try await lines(bench.search("报价单")).last == "没查：iCloud 云盘、Dropbox、OneDrive-Personal等")
        add(Self.cloud, "iCloud 云盘"); add(Self.one, "Dropbox"); add(Self.two + "/项目", "项目")   // 只加了里面的一个文件夹还算没查
        #expect(try await lines(bench.search("报价单")).last == "没查：OneDrive-Personal、归档盘、隐藏文件夹等")
        add(Self.two, "OneDrive-Personal"); #expect(try await lines(bench.search("报价单")).last == "没查：归档盘、隐藏文件夹、开发缓存")
        #expect(Set(disk.listed) == [Self.clouds] && disk.opened.isEmpty)
    }
    @Test func 不略过隐藏文件夹时_网盘跟着个人文件夹一起查_没加个人文件夹照样写() async throws {
        try turnOff(); disk.folder(Self.one); bench.settings.excludes.removeAll { $0 == .hidden }
        #expect(try await lines(bench.search("报价单")).last == "没查：个人、Dropbox、开发缓存")
        add(Self.home, "个人"); #expect(try await lines(bench.search("报价单")).last == "没查：开发缓存")
        bench.settings.excludes = ExcludeRule.defaults; #expect(try await lines(bench.search("报价单")).last == "没查：Dropbox、隐藏文件夹、开发缓存")
    }
    @Test func 网盘那一层不答复先不写_答了再补_去处里不列也不去读() async throws {
        disk.folder(Self.one); disk.stick(Self.clouds); defer { disk.unstick() }
        let spots = try await bench.search("", only: .folders); #expect(spots.isDone && spots.titles == ["个人", "桌面", "文稿", "下载"] && disk.stuckCalls == 0)
        let answer = try await bench.search("报价单"); #expect(answer.isDone && lines(answer).last == "没查：隐藏文件夹、开发缓存" && disk.stuckCalls == 1)
        disk.unstick(); #expect(await eventually { lines(answer).last == "没查：Dropbox、隐藏文件夹、开发缓存" })
        #expect(try await bench.search("", only: .folders).titles == spots.titles)
    }
    @Test func 没有索引时加不了目录_给的是规则() async throws {
        let bare = FilesBench(hasIndex: false); bare.disk.mount(Self.drive); let answer = try await bare.search("报价单")
        #expect(lines(answer).last == "没查：归档盘、隐藏文件夹、开发缓存" && buttons(answer) == ["换个目录…", "看不查找的规则"])
    }
    @Test func 写了筛选_按钮仍至多两个_先清除筛选() async throws {
        try turnOff(); #expect(try await buttons(bench.search("报价单 ext:pdf")) == ["清除筛选", "换个目录…"])
    }
    @Test func 在文件夹里没找到_不提别处_也不去问() async throws {
        disk.lead(Self.cloud); disk.mount(Self.drive); disk.folder(FilesBench.work); disk.stick("/Volumes"); defer { disk.unstick() }
        let answer = try await bench.search("\(FilesBench.work)/没有的")
        #expect(answer.isDone && lines(answer).last == "没查：隐藏文件夹、开发缓存" && disk.stuckCalls == 0)
    }
    @Test func 在云盘里没找到_查了写访达里的叫法() async throws {
        disk.folder(Self.cloud); let answer = try await bench.start("没有的", [FileToken.place(.init(root: nil, path: Self.cloud)).token]); await answer.task?.value
        #expect(answer.isDone && lines(answer).prefix(2) == ["没有结果", "查了：iCloud 云盘"])
    }
    @Test func 有结果就不问盘_没结果才问_盘不答复先不写_答了再补() async throws {
        disk.mount(Self.drive); disk.lead(Self.cloud); disk.stick("/Volumes"); defer { disk.unstick() }
        bench.spotlight.set { $0.names = [[file(Self.home + "/报价.md")]] }
        let found = try await bench.search("报价"); #expect(found.isDone && found.titles == ["报价.md"] && found.last?.emptyText == nil && disk.stuckCalls == 0)
        bench.spotlight.set { $0.names = [] }
        let answer = try await bench.search("报价单")
        #expect(answer.isDone && lines(answer).last == "没查：iCloud 云盘、隐藏文件夹、开发缓存" && disk.stuckCalls == 1 && answer.batches.allSatisfy { $0.isFinal || $0.emptyText == nil })
        disk.unstick(); #expect(await eventually { lines(answer).last == "没查：iCloud 云盘、归档盘、隐藏文件夹等" } && answer.isDone)
    }
    /// 等盘的头 80 毫秒里停用：不能再开一个取消不到的任务去等它。
    @Test(arguments: [false, true]) func 刚去问盘就停用_不等那块盘(_ isSpots: Bool) async throws {
        await #expect(processExitsWith: .success) { [isSpots = isSpots as Bool] in do { try await 没查的地方().stops(isSpots) } catch { Issue.record("\(error)") } }
    }
    private func stops(_ isSpots: Bool) async throws {
        disk.stick("/Volumes"); bench.freeLater()
        let component = try await bench.component(), answer = try await bench.start(isSpots ? "" : "报价单", only: isSpots ? .folders : nil)
        #expect(await eventually { disk.stuckCalls == 1 })
        let cost = Cost(); try await component.shutdown(); let spent = cost.spent
        #expect(disk.isStuck("/Volumes") && spent < .seconds(1), "花了 \(spent)")
        await answer.task?.value; #expect(!answer.isDone)
    }

    // MARK: 拼音

    @Test func 全是英文字母_靠系统搜索查个人文件夹_说拼音用不了_先加目录() async throws {
        let answer = try await bench.search("bjd", only: .files)
        #expect(lines(answer) == ["没有结果", "查了：个人", "拼音只能在添加过的目录里用"] && buttons(answer) == ["添加目录…", "换个目录…"])
        #expect(try await buttons(bench.search("bjd ext:pdf")) == ["清除筛选", "添加目录…"])
        disk.mount(Self.drive)   // 还有整块没查的，两样都说
        #expect(try await lines(bench.search("bjd")) == ["没有结果", "查了：个人", "没查：归档盘、隐藏文件夹、开发缓存", "拼音只能在添加过的目录里用"])
    }
    @Test(arguments: ["报价", "bjd2026", "bjd 合同", "café"]) func 不全是英文字母_不提拼音(_ text: String) async throws {
        let answer = try await bench.search(text); #expect(lines(answer).last == "没查：隐藏文件夹、开发缓存" && buttons(answer) == ["换个目录…", "看不查找的规则"])
    }
    @Test func 系统搜索关着_个人文件夹加过_在文件夹里_没有索引_都不提拼音() async throws {
        try turnOff(); let off = try await bench.search("bjd"); #expect(lines(off).last == "没查：个人、隐藏文件夹、开发缓存" && buttons(off) == ["换个目录…", "添加目录…"])
        bench.spotlight.set { $0.missing = [] }; disk.folder(FilesBench.work)
        #expect(try await lines(bench.search("\(FilesBench.work)/bjd")).last == "没查：隐藏文件夹、开发缓存")
        add(Self.home, "个人"); #expect(try await lines(bench.search("bjd")) == ["没有结果", "查了：工作目录、合同、个人", "没查：隐藏文件夹、开发缓存"])
        let bare = FilesBench(hasIndex: false); bare.settings.roots = bench.settings.roots   // 加过也没有索引在查，靠的还是系统搜索
        #expect(try await lines(bare.search("bjd")) == ["没有结果", "查了：个人", "没查：隐藏文件夹、开发缓存"])
    }

    // MARK: 有应用命中，文件一个也没有

    @Test func 加过别的目录_个人文件夹没查_给一行小字_能就地添加目录() async throws {
        try turnOff(); let answer = try await bench.search("流水"), miss = try #require(answer.last?.missNotice)
        #expect(miss.text == "没找到文件，个人文件夹没查" && miss.category == .files && miss.button?.title == "添加目录…" && miss.button?.asksSystem == true && answer.batches.allSatisfy { $0.isFinal || $0.missNotice == nil })
        #expect(answer.notices.isEmpty && lines(answer).first == "没有结果")
        bench.fakes.files.onPick = { _ in URL(filePath: Self.home) }
        bench.index.answer = { _ in IndexAnswer(hits: [FileHit(path: Self.home + "/流水.md", kind: .file, level: 0)]) }
        guard case .run(let run)? = miss.button?.effect else { Issue.record("没有按钮"); return }
        try await run(); #expect(await eventually { answer.titles == ["流水.md"] && answer.isDone } && answer.last?.missNotice == nil && bench.settings.roots.last?.title == "个人")
    }
    @Test func 找到了_还没扫完_只写一个字母_只看文件_都不给() async throws {
        try turnOff()
        #expect(try await bench.search("l").last?.missNotice == nil); #expect(try await bench.search("流水", only: .files).last?.missNotice == nil)
        bench.index.answer = { [id = bench.workID] _ in IndexAnswer(incomplete: [id]) }; let scanning = try await bench.start("流水")
        #expect(await eventually { scanning.isDone } && scanning.last?.missNotice == nil && scanning.notices.count == 1)
        bench.index.answer = { _ in IndexAnswer(hits: [FileHit(path: FilesBench.work + "/流水.md", kind: .file, level: 0)]) }
        #expect(try await bench.search("流水").last?.missNotice == nil)
    }
    @Test func 个人文件夹查过_就不多出一行() async throws {
        try bench.addRoots(); #expect(try await bench.search("流水").last?.missNotice == nil)   // 系统搜索在查
        bench.spotlight.set { $0.missing = nil }; add(Self.home, "个人"); #expect(try await bench.search("流水").last?.missNotice == nil)
    }
    @Test(arguments: [true, false]) func 一个目录都没加_不给这一行_点过不用的只在文件里有卡(declined: Bool) async throws {
        bench.spotlight.set { $0.missing = nil }; bench.settings.hasDeclinedFolders = declined
        let all = try await bench.search("流水"); #expect(all.isDone && all.last?.missNotice == nil && all.last?.notices.map(\.id) == (declined ? [] : ["setup"]))
        let files = try await bench.search("流水", only: .files); #expect(files.last?.missNotice == nil && files.last?.notices.map(\.id) == ["setup"])
    }

    // MARK: 去处

    @Test func 文件夹空着时列出云盘_没有就不列_加过的不列两遍() async throws {
        disk.mount(Self.drive); #expect(try await bench.search("", only: .folders).titles == ["个人", "桌面", "文稿", "下载", "归档盘"])
        disk.lead(Self.cloud); let answer = try await bench.search("", only: .folders)
        #expect(answer.isDone && answer.titles == ["个人", "桌面", "文稿", "下载", "iCloud 云盘", "归档盘"] && answer.items[4].icon == .symbol("cloud") && answer.items[4].enter != nil && disk.opened.isEmpty)
        add(Self.cloud, "iCloud 云盘"); #expect(try await bench.search("", only: .folders).titles == answer.titles)
        disk.stick("→" + Self.cloud); defer { disk.unstick() }
        let stuck = try await bench.start("", only: .folders); #expect(await eventually { stuck.titles == ["个人", "桌面", "文稿", "下载", "归档盘", "iCloud 云盘"] } && !stuck.isDone)
        disk.unstick(); await stuck.task?.value; #expect(stuck.isDone && stuck.titles == answer.titles)
    }
}
