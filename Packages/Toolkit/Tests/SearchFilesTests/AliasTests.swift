import Contracts
import Foundation
import SearchCommon
@testable import SearchFiles
import Testing
import ToolkitTestSupport

/// 规格 search-extras 第 5 节「文件夹别名」。
@MainActor @Suite struct 文件夹别名 {
    private let bench = FilesBench()
    private static let work = FilesBench.work, deal = work + "/合同", outside = "/Users/Shared/素材", far = "/Volumes/归档盘/旧账"
    init() throws { bench.disk.folder(FilesBench.home); bench.disk.folder(Self.work); bench.disk.folder(Self.deal); bench.disk.folder(Self.outside); bench.disk.plug("盘", at: "/Volumes/归档盘"); bench.disk.folder(Self.far) }
    private func name(_ path: String, _ alias: String, volume: String = "boot", in bench: FilesBench? = nil) {
        let relative = String(path.dropFirst(volume == "boot" ? 1 : "/Volumes/归档盘/".count))
        (bench ?? self.bench).settings.aliases.append(FolderAlias(place: SavedPlace(VolumeSpot(volume: volume, relative: relative), path: path), alias: alias))
    }
    private func edit(_ row: SearchResult?) throws -> SearchEdit {
        guard case .edit(let edit)? = row?.actions.first(where: { $0.id == "alias" })?.effect else { throw ActionError.notAccepted }
        return edit
    }

    // MARK: 查找

    @Test func 没有索引_系统搜索也关着_照样找得到() async throws {
        let bench = FilesBench(hasIndex: false)
        bench.spotlight.set { $0.missing = nil }; bench.disk.folder(Self.outside); name(Self.outside, "sc", in: bench)
        for only in [nil, SearchCategory.folders] {
            let answer = try await bench.search("sc", only: only), row = try #require(answer.items.first)
            #expect(answer.items.count == 1 && answer.isDone && row.id == Self.outside && row.title == "素材" && row.level == 0 && row.accessories == [.tag("sc")] && row.category == .folders && row.enter != nil && row.container != nil)
        }
        #expect(try await bench.search("sc", only: .files).items.isEmpty)
        try await bench.act("open", on: try #require(try await bench.search("SC").items.first)); #expect(bench.fakes.files.opened.map(\.path) == [Self.outside])
    }
    @Test func 完全相同第0级_开头相同第1级_几个词都要命中_名称对得上的不画() async throws {
        name(Self.deal, "ht x"); name(Self.outside, "htk")
        #expect(try await bench.search("ht x").items.map { [$0.title, "\($0.level)"] } == [["合同", "0"]])
        #expect(try await bench.search("ht").items.map(\.level) == [1, 1])
        #expect(try await bench.search("htk 素材").titles == ["素材"]); #expect(try await bench.search("htk 别的").items.isEmpty)
        #expect(try await bench.search("htk -素材").items.isEmpty); #expect(try await bench.search("htk 种类:图片").items.isEmpty)
        #expect(try await bench.search("Shared/htk").titles == ["素材"]); #expect(try await bench.search("别处/htk").items.isEmpty)
        bench.spotlight.set { $0.names = [[file(Self.outside, kind: .folder)]] }
        #expect(try await bench.search("素材").items.first?.accessories.contains(.tag("htk")) == false)
    }
    @Test func 索引与系统搜索也给了_合成一行_不套不查找() async throws {
        try bench.addRoots(); name(Self.deal, "同")
        bench.index.answer = { _ in IndexAnswer(hits: [FileHit(path: Self.deal, kind: .folder, level: 3, root: bench.contractsID, inode: 9)]) }
        bench.spotlight.set { $0.names = [[file(Self.deal, kind: .folder)]] }
        let row = try #require(try await bench.search("同").items.first); #expect(row.level == 0 && row.accessories.last == .tag("同"))
        #expect(try await bench.search("同").items.count == 1)
        let hidden = Self.work + "/node_modules"
        bench.index.answer = { _ in IndexAnswer() }; bench.spotlight.set { $0.names = [] }
        bench.disk.folder(hidden); name(hidden, "nm")
        #expect(try await bench.search("nm").titles == ["node_modules"])
    }
    @Test func 同一个别名两个都列_固定的图钉照画() async throws {
        name(Self.deal, "gz"); name(Self.outside, "GZ")
        bench.settings.pins = [PinnedFile(place: bench.settings.aliases[0].place, isFolder: true)]
        let items = try await bench.search("gz").items
        #expect(items.map(\.title) == ["合同", "素材"] && items[0].accessories == [.tag("gz"), .symbol("pin.fill", name: "已固定")])
    }
    @Test func 浏览时只给里面的_换个目录时也挑得到() async throws {
        try bench.addRoots(); name(Self.deal, "kk"); name(Self.outside, "kk")
        bench.index.answer = { _ in IndexAnswer() }
        let inside = try await bench.start("kk", [FileToken.place(.init(root: nil, path: Self.work)).token]); await inside.task?.value
        #expect(inside.titles == ["合同"])
        let choosing = try await bench.start("kk", [FileToken.choosing(text: "报价").token]); await choosing.task?.value
        // 「合同」自己就是加过的目录，也只列一行。
        #expect(choosing.titles.sorted() == ["合同", "素材"] && choosing.items.allSatisfy { $0.accessories.contains(.tag("kk")) })
    }

    // MARK: 找不找得到

    @Test func 不在了_换成了文件_盘没插的不列() async throws {
        name(Self.deal, "gz"); name(Self.outside, "gz"); name(Self.far, "gz", volume: "盘")
        bench.disk.put(Self.deal, .missing); bench.disk.put(Self.outside)
        #expect(try await bench.search("gz").titles == ["旧账"])
        bench.disk.plug("盘", at: nil); #expect(try await bench.search("gz").items.isEmpty)
        #expect(bench.settings.aliases.count == 3)   // 记录留着
    }
    @Test func 盘换了挂载点也找得到_新路径存回去() async throws {
        name(Self.far, "gz", volume: "盘")
        let now = "/Volumes/归档盘 1/旧账"
        bench.disk.plug("盘", at: "/Volumes/归档盘 1"); bench.disk.folder(now); bench.disk.plug("别的盘", at: "/Volumes/归档盘")
        #expect(try await bench.search("gz").items.map(\.id) == [now] && bench.settings.aliases.map(\.place.path) == [now])
    }
    @Test func 撤了权的目录里面的不碰() async throws {
        try bench.addRoots(.denied); let inner = Self.work + "/内部"
        bench.disk.folder(inner); name(inner, "gz")
        #expect(try await bench.search("gz").items.isEmpty && !bench.disk.asked.contains(inner) && !bench.disk.looked.contains(inner))
    }
    @Test func 一块盘不答复_别的照样列出来() async throws {
        name(Self.deal, "gz"); name(Self.far, "gz", volume: "盘"); bench.disk.stick(Self.far); defer { bench.disk.unstick() }
        let answer = try await bench.start("gz")
        #expect(await eventually { answer.isDone && answer.titles == ["合同"] })
        for _ in 0..<5 { _ = try await bench.start("gz") }
        #expect(bench.disk.stuckCalls == 1)   // 每打一个字不会又停住一条线程
    }

    // MARK: 设置别名

    @Test func 就地设_去掉首尾空格_当场能用_清空就是删掉() async throws {
        bench.spotlight.set { $0.names = [[file(Self.deal, kind: .folder), file(Self.work + "/合同.md")]] }
        let answer = try await bench.search("合同"), row = try #require(answer.items.first { $0.id == Self.deal }), titles = row.actions.map(\.title)
        #expect(titles.firstIndex(of: "设置别名…") == titles.firstIndex(of: "固定").map { $0 + 1 } && answer.items.filter { $0.actions.contains { $0.id == "alias" } }.count == 1)
        let outcome = try await edit(row).commit("  ht ")
        #expect(outcome.keepsRow && outcome.text == "已设置别名" && bench.settings.aliases == [FolderAlias(place: SavedPlace(VolumeSpot(volume: "boot", relative: String(Self.deal.dropFirst())), path: Self.deal), alias: "ht")])
        #expect(try edit(answer.items.first { $0.id == Self.deal }).text == "ht" && bench.index.applied.count == 1)   // 索引不为它对账
        bench.spotlight.set { $0.names = [] }
        let found = try await bench.search("ht"), named = try #require(found.items.first); #expect(named.accessories == [.tag("ht")])
        #expect(try await edit(named).validate("  ") == nil)
        #expect(try await edit(named).commit(" ").text == "已清除别名" && bench.settings.aliases.isEmpty && found.items.first?.accessories.isEmpty == true)
        #expect(try await bench.search("ht").items.isEmpty)
    }
    @Test func 不能用的写在输入框下面_满了先清除一个_改已有的不算() async throws {
        for index in 0..<31 { name("\(Self.work)/旧\(index)", "旧\(index)") }
        name(Self.deal, "gz")
        let own = try edit(try await bench.search("gz").items.first)
        for (text, problem) in [("a/b", "别名里不能有 /"), ("种类:图片", "这是筛选的写法，不能当别名"), ("gz2", nil)] { #expect(await own.validate(text) == problem) }
        bench.spotlight.set { $0.names = [[file(Self.outside, kind: .folder)]] }
        #expect(try await edit(bench.search("素材").items.first).validate("sc") == "先清除一个别名")
    }
    @Test func 固定一组里也能设() async throws {
        bench.settings.pins = [PinnedFile(place: SavedPlace(VolumeSpot(volume: "boot", relative: String(Self.deal.dropFirst())), path: Self.deal), isFolder: true)]
        let row = try #require(try await bench.start("").followed().items.first); #expect(await row.verify?() == nil)
        _ = try await edit(row).commit("gz"); #expect(bench.settings.aliases.map(\.alias) == ["gz"])
    }

    // MARK: 设置里的表单

    private func model() -> FilesSettingsModel { let model = FilesSettingsModel(context: bench.bench.settingsContext(for: "search.files")); model.start(); return model }
    @Test func 表单_不在了写出来能清除_加一个_不能用的不存() async throws {
        name(Self.deal, "gz"); name(Self.outside, "sc"); name(Self.far, "jz", volume: "盘")
        bench.disk.put(Self.outside, .missing); bench.disk.plug("盘", at: nil)
        let model = model(); model.openAliases()
        #expect(await eventually { model.rows.map(\.state) == [.here(Self.deal), .gone, .offline] })
        let sheet = Offscreen.host(FolderAliasSheet(model: model))
        #expect(await eventually { let texts = sheet.elements.compactMap { $0.value as? String ?? $0.label }; return texts.contains("不在了") && texts.contains("磁盘未连接") && texts.contains("个人 / Work") })
        sheet.elements.first { $0.label == "清除「素材」的别名" && $0.role == .button }?.press()
        #expect(bench.settings.aliases.map(\.alias) == ["gz", "jz"] && model.rows.count == 2)
        let new = Self.work + "/报价"
        bench.disk.folder(new); bench.fakes.files.onPick = { _ in URL(filePath: new) }
        model.addAliasFolder(); #expect(await eventually { model.rows.count == 3 && model.focus == model.rows[2].id })
        #expect(bench.settings.aliases.count == 2)   // 还没填，不存
        model.addAliasFolder(); #expect(await eventually { bench.fakes.files.picks.count == 2 }); #expect(model.rows.count == 3)
        model.rows[2].text = "种类:图片"; model.commit(model.rows[2].id)
        #expect(model.aliasNote == "这是筛选的写法，不能当别名" && bench.settings.aliases.count == 2)
        model.rows[2].text = " GZ "; model.commit(model.rows[2].id)
        #expect(model.aliasNote == "「合同」也用 GZ，搜索时两个都会列出" && bench.settings.aliases.last?.alias == "GZ" && bench.settings.aliases.last?.place.name == "报价")
        model.rows[0].text = ""; model.closeAliases()
        #expect(bench.settings.aliases.map(\.alias) == ["jz", "GZ"] && !model.showsAliases && model.settings.aliases.count == 2)
        model.stop()
    }
    @Test func 面板里设了_开着的设置页跟着变() async throws {
        let model = model(); bench.spotlight.set { $0.names = [[file(Self.deal, kind: .folder)]] }
        _ = try await edit(bench.search("合同").items.first).commit("ht")
        #expect(model.settings.aliases.count == 1); model.stop()
    }
    @Test(arguments: ["hx", ""]) func 表单开着时面板里改了或清了_点完成不写回去(_ new: String) async throws {
        name(Self.deal, "ht"); name(Self.outside, "sc")
        let model = model(); model.openAliases()
        _ = try await edit(bench.search("ht").items.first).commit(new)
        let expected = new.isEmpty ? ["sc"] : [new, "sc"]
        #expect(model.rows.map(\.text) == expected)
        model.closeAliases(); #expect(bench.settings.aliases.map(\.alias) == expected); model.stop()
    }
    @Test func 表单开着时面板里改了_正在改的那行留着_新设的也列出来() async throws {
        name(Self.deal, "ht"); name(Self.outside, "sc")
        let model = model(); model.openAliases(); model.rows[0].text = "hy"
        _ = try await edit(bench.search("ht").items.first).commit("hx")
        #expect(model.rows.map(\.text) == ["hy", "sc"])
        let new = Self.work + "/报价"
        bench.disk.folder(new); bench.spotlight.set { $0.names = [[file(new, kind: .folder)]] }
        _ = try await edit(bench.search("报价").items.first).commit("bj")
        #expect(model.rows.map(\.text) == ["hy", "sc", "bj"])
        model.rows[1].text = ""; model.commit(model.rows[1].id); #expect(model.rows.map(\.text) == ["hy", "", "bj"])   // 自己清的，这一行留到表单关掉
        model.closeAliases(); #expect(bench.settings.aliases.map(\.alias) == ["hy", "bj"]); model.stop()
    }
    @Test(arguments: [(RootStatus.Display.offline, AliasedFolder.State.offline, "磁盘未连接"), (.denied, .denied, "没有权限"), (.missing, .gone, "不在了")])
    func 在加过的目录里_目录读不了时写出原因_不碰里面的(_ display: RootStatus.Display, _ state: AliasedFolder.State, _ text: String) async throws {
        _ = try await bench.component(); try bench.addRoots(display)
        let inner = Self.work + "/内部"; name(inner, "nb")
        if display != .denied { bench.disk.put(Self.work, .missing); bench.disk.put(inner, .missing) }
        let model = model(); model.openAliases()
        #expect(await eventually { model.rows.map(\.state) == [state] })
        #expect(display == .missing || !bench.disk.asked.contains(inner) && !bench.disk.looked.contains(inner))
        let sheet = Offscreen.host(FolderAliasSheet(model: model))
        #expect(await eventually { sheet.elements.contains { ($0.value as? String ?? $0.label) == text } }); model.stop()
    }
}

/// 真的磁盘，只在自己建的临时目录里。
@MainActor @Suite final class 文件夹别名在真的磁盘上 {
    private let bench = FilesBench(hasIndex: false), root: String, disk = SystemFileDisk()
    init() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SearchAliases-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "工作/合同/里"), withIntermediateDirectories: true)
        let real = try #require(realpath(folder.path, nil)); defer { free(real) }
        root = String(cString: real)
        bench.spotlight.set { $0.missing = nil }
        bench.bench.capabilities.register(.fileDisk) { _ in SystemFileDisk() }
    }
    isolated deinit { try? FileManager.default.removeItem(atPath: root) }

    @Test func 改名移动后别名跟着走_撤销也回去() async throws {
        bench.settings.aliases = try [("/工作/合同", "gz"), ("/工作/合同/里", "lm")].map { FolderAlias(place: SavedPlace(try #require(disk.spot(of: root + $0.0)), path: root + $0.0), alias: $0.1) }
        func find(_ alias: String) async throws -> SearchResult { try #require(try await bench.search(alias).items.first) }
        guard case .edit(let edit)? = try await find("gz").actions.first(where: { $0.id == "rename" })?.effect else { return #expect(Bool(false)) }
        let renamed = try await edit.commit("老合同")
        #expect(try await find("gz").id == root + "/工作/老合同"); #expect(try await find("lm").id == root + "/工作/老合同/里")
        try await renamed.undo?(); #expect(try await find("gz").id == root + "/工作/合同")
        bench.fakes.files.onPick = { [root] _ in URL(filePath: root) }
        guard case .change(let move)? = try await find("gz").actions.first(where: { $0.id == "move" })?.effect else { return #expect(Bool(false)) }
        _ = try await move(); #expect(try await find("gz").id == root + "/合同"); #expect(try await find("lm").id == root + "/合同/里")
        try FileManager.default.removeItem(atPath: root + "/合同"); #expect(try await bench.search("gz").items.isEmpty)
    }
    @Test func 表单开着时从面板改名_点完成不多出一条_正在打的字留着() async throws {
        bench.settings.aliases = try [("/工作/合同", "gz"), ("/工作/合同/里", "lm")].map { FolderAlias(place: SavedPlace(try #require(disk.spot(of: root + $0.0)), path: root + $0.0), alias: $0.1) }
        let model = FilesSettingsModel(context: bench.bench.settingsContext(for: "search.files")); model.start(); model.openAliases()
        model.rows[1].text = "里面"; model.focus = model.rows[1].id
        guard case .edit(let edit)? = try await bench.search("gz").items.first?.actions.first(where: { $0.id == "rename" })?.effect else { return #expect(Bool(false)) }
        _ = try await edit.commit("老合同")
        #expect(model.rows.map(\.place.path) == ["/工作/老合同", "/工作/老合同/里"].map { root + $0 } && model.rows.map(\.text) == ["gz", "里面"] && model.focus == model.rows[1].id)
        model.closeAliases(); model.stop()
        #expect(bench.settings.aliases.map { [$0.alias, $0.place.path] } == [["gz", root + "/工作/老合同"], ["里面", root + "/工作/老合同/里"]])
    }
}
