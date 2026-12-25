import Contracts
import Foundation
@testable import SearchApps
import SearchCommon
import SearchFiles
@testable import SearchIndex
import Testing
import ToolkitTestSupport

/// 应用、文件两个组件与独立索引接在一起，从命令中心走到磁盘。面板怎么混排在应用测试里。
@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) final class 搜索整条链路 {
    private let world: SearchWorld
    init() throws { world = try SearchWorld() }
    private var bench: Bench { world.bench }
    private func resume() async throws { try await bench.run("search.files.sync", from: .resume) }
    /// 目录都收全了，也没有在做的。
    private func scanned() async -> Bool { await soon { world.index?.isIdle == true && !world.displays.isEmpty && world.displays.allSatisfy { $0 == .current } } }
    private func found(_ text: String) async -> [String] {
        let answer = world.ask(text)
        #expect(await soon { answer.isDone })
        return answer.ids("files")
    }

    @Test func 一句话两个来源一起答_系统搜索与独立索引的同一个文件只出一行() async throws {
        let app = try world.app("流水账"), inside = try world.file("工作/流水账.txt"), outside = world.elsewhere("流水账旧.txt")
        try world.remember("工作"); try await resume(); #expect(await scanned())
        world.spotlight.hold()
        let answer = world.ask("流水账")
        #expect(await soon { answer.ids("files") == [inside] && answer.ids("apps") == [app] })
        // 系统搜索还没答完，不能算查完。
        #expect(!answer.isDone && answer.batches["files"]?.last?.isFinal == false)
        #expect(await soon { world.spotlight.searches.count == 1 })
        world.spotlight.release(0, inside, outside)
        #expect(await soon { answer.isDone } && answer.ids("files") == [inside, outside])
        guard case .run(let open)? = answer.row(app)?.actions.first?.effect else { Issue.record("没有打开"); return }
        try await open(); #expect(world.workspace.opened == [app])
    }
    @Test func 换了词_上一次的结果晚到也不送出来_系统查询当场停() async throws {
        let old = world.elsewhere("报价单.txt"), new = world.elsewhere("合同.txt"), session = UUID()
        world.spotlight.hold()
        let first = world.ask("报价", session: session)
        #expect(await soon { world.spotlight.searches.count == 1 })
        let batches = first.batches["files"]?.count
        let second = world.ask("合同", session: session)
        #expect(await soon { world.spotlight.searches.count == 2 && world.spotlight.ended == 1 })
        world.spotlight.release(0, old); world.spotlight.release(1, new)
        #expect(await soon { second.isDone } && second.ids("files") == [new])
        #expect(first.batches["files"]?.count == batches && first.ids("files").isEmpty)
        // 收起：在查的停下，不再有人收。
        let third = world.ask("报价", session: session)
        #expect(await soon { world.spotlight.searches.count == 3 })
        world.center.searchEnded(session)
        #expect(await soon { world.spotlight.ended == 3 })
        #expect(third.batches["files"]?.last?.isFinal != true)
    }
    @Test func 写了目录条件只问文件_只在那个目录里找() async throws {
        try world.app("报价"); let inside = try world.file("工作/合同/报价.txt"); try world.file("工作/发票/报价.txt")
        try world.remember("工作"); try await resume(); #expect(await scanned())
        let lifted = try #require(world.center.liftSearch("files", "合同/报价"))
        #expect(lifted.tokens.map(\.title) == ["合同"] && lifted.rest == "报价" && world.center.liftSearch("apps", "合同/报价") == nil)
        #expect(await found("合同/报价") == [inside] && world.apps.listed.isEmpty)
    }

    /// 没加进搜索目录，系统搜索也关着：别名照样找得到；应用用了同一个别名，两个都列。
    @Test func 应用与文件夹用同一个别名_两个都列() async throws {
        let app = try world.app("流水账"), folder = world.root + "/别处/合同"; try world.file("别处/合同/甲.md")
        world.spotlight.turnOff()
        let apps = world.fakes.vault.preferences("search.apps", version: 1); var own = AppsSettings.load(apps)
        own.aliases = [AliasRecord(alias: "ht", path: app, name: "流水账")]; try apps.save(own)
        let spot = try #require(world.disk.spot(of: folder))
        try FilesSettings.edit(world.fakes.vault.preferences("search.files", version: 1)) { $0.aliases = [FolderAlias(place: SavedPlace(spot, path: folder), alias: "ht")] }
        let answer = world.ask("ht"); #expect(await soon { answer.isDone })
        #expect(answer.ids("apps") == [app] && answer.ids("files") == [folder] && [app, folder].allSatisfy { answer.row($0)?.level == 0 && answer.row($0)?.accessories.contains(.tag("ht")) == true })
    }

    /// 没加过目录的不多出一行；加过别的，开应用时说一句个人文件夹没查；文件找到了就不说。
    @Test func 系统搜索关着_应用命中而文件没有_加过别的目录才说个人文件夹没查() async throws {
        let app = try world.app("流水账"); try world.file("工作/报价.txt"); world.spotlight.turnOff()
        try FilesSettings.edit(world.fakes.vault.preferences("search.files", version: 1)) { $0.hasDeclinedFolders = true }
        let bare = world.ask("流水账"); #expect(await soon { bare.isDone } && bare.ids("apps") == [app] && bare.batches["files"]?.last?.missNotice == nil && bare.batches["files"]?.last?.notices.isEmpty == true)
        try world.remember("工作"); try await resume(); #expect(await scanned())
        let answer = world.ask("流水账"); #expect(await soon { answer.isDone } && answer.ids("apps") == [app] && answer.batches["files"]?.last?.missNotice?.text == "没找到文件，个人文件夹没查")
        let found = world.ask("报价"); #expect(await soon { found.isDone } && found.ids("files").count == 1 && found.batches["files"]?.last?.missNotice == nil)
    }

    /// 索引查到的带着文件戳，改动、撤销之后再查，各是最新的样子。
    @Test func 改名_移到废纸篓与撤销_索引跟着变() async throws {
        let old = try world.file("工作/流水账.txt"), new = world.root + "/工作/流水账二.txt"
        try world.remember("工作"); try await resume(); #expect(await scanned())
        func row(_ path: String) async throws -> SearchResult {
            let answer = world.ask("流水账"); #expect(await soon { answer.isDone })
            return try #require(answer.row(path))
        }
        func effect(_ id: String, _ row: SearchResult) throws -> SearchResult.Action.Effect { try #require(row.actions.first { $0.id == id }).effect }
        guard case .edit(let edit) = try effect("rename", await row(old)) else { Issue.record("没有改名"); return }
        let renamed = try await edit.commit("流水账二.txt"); #expect(renamed.text == "已改名")
        for _ in 0..<200 where await found("流水账") != [new] { try await Task.sleep(for: .milliseconds(50)) }
        #expect(await found("流水账") == [new])
        guard case .change(let trash) = try effect("trash", await row(new)) else { Issue.record("没有移到废纸篓"); return }
        let gone = try await trash()
        for _ in 0..<200 where await found("流水账") != [] { try await Task.sleep(for: .milliseconds(50)) }
        #expect(await found("流水账") == [])
        try await gone.undo?()
        for _ in 0..<200 where await found("流水账") != [new] { try await Task.sleep(for: .milliseconds(50)) }
        #expect(await found("流水账") == [new])
    }
    /// 索引与系统搜索给的行都一样。
    @Test func 找到的图片交给收图片的功能_被换掉的复核就停下_关了就不列() async throws {
        let indexed = try world.file("工作/门头.png"), outside = world.elsewhere("门头.heic"); try world.file("工作/门头.txt")
        try world.remember("工作"); try await resume(); #expect(await scanned())
        world.spotlight.hold()
        func ask() async throws -> SearchWorld.Answer {
            let count = world.spotlight.searches.count, answer = world.ask("门头")
            #expect(await soon { world.spotlight.searches.count == count + 1 }); world.spotlight.release(count, outside)
            #expect(await soon { answer.isDone }); return answer
        }
        let answer = try await ask()
        for path in [indexed, outside] {
            let row = try #require(answer.row(path)), action = try #require(row.actions.first { $0.id == "desk.edit" })
            guard case .run(let edit) = action.effect else { Issue.record("不是直接执行的"); return }
            #expect(await row.verify?() == nil); try await edit()
        }
        #expect(bench.instance(PictureDesk.self)?.got == [indexed, outside].map { FileRef(URL(filePath: $0), grant: .searchResult) })
        #expect(answer.row(world.root + "/工作/门头.txt")?.actions.contains { $0.id == "desk.edit" } == false)
        let row = try #require(answer.row(indexed))
        try FileManager.default.moveItem(atPath: indexed, toPath: world.root + "/搬走.png"); try world.file("工作/门头.png")
        #expect(await row.verify?() == "文件不在原处了")
        try await bench.runtime.disable(["desk"])
        #expect(try await ask().row(outside)?.actions.contains { $0.id == "desk.edit" } == false)
    }
    /// 加整个个人文件夹时，资源库带着隐藏标志，由「隐藏文件夹」规则挡下，里面一行也不收。
    @Test func 带隐藏标志的资源库_里面一行也没有() async throws {
        let note = try world.file("个人/文稿/流水账.md")
        try world.file("个人/Library/流水账.db"); try world.file("个人/Library/Mobile Documents/云端/流水账.md")
        #expect(chflags(world.root + "/个人/Library", UInt32(UF_HIDDEN)) == 0)
        try world.remember("个人"); try await resume(); #expect(await scanned())
        #expect(world.index?.roots.first?.count == 2 && world.index?.skipped.isEmpty == true)   // 「文稿」与里面那个
        #expect(await found("流水账") == [note]); #expect(await found("Library") == [])
    }
    /// 被内置规则略过的，添加以后里面的文件马上搜得到（决策 10）。
    @Test func 略过的文件夹添加成搜索目录_里面的搜得到_撤销又搜不到() async throws {
        try world.file("工作/项目/Cargo.toml"); let deep = try world.file("工作/项目/target/甲/流水账.md"), folder = world.root + "/工作/项目"
        try world.remember("工作"); try await resume(); #expect(await scanned())
        #expect(await found("流水账") == [])
        let answer = world.ask("\(folder)/"); #expect(await soon { answer.isDone })
        guard case .change(let add)? = answer.row(folder + "/target")?.actions.first(where: { $0.id == "addFolder" })?.effect else { Issue.record("没有添加到搜索目录"); return }
        let done = try await add(); #expect(done.keepsRow && world.files.roots.map(\.path) == [world.root + "/工作", folder + "/target"])
        #expect(await soon { world.index?.isIdle == true && world.displays == [.current, .current] }); #expect(await found("流水账") == [deep])
        try await done.undo?(); #expect(await soon { world.index?.isIdle == true && world.displays == [.current] }); #expect(await found("流水账") == [])
    }

    /// 索引给略过的文件夹留了一行，会答「没有，而且数得准」；`dist` 只收了第一层。
    @Test func 系统搜索关着_进了被略过的文件夹照样往下找() async throws {
        try world.file("工作/项目/Cargo.toml"); try world.file("工作/项目/package.json")
        let deep = try world.file("工作/项目/target/甲/报价深.md"), top = try world.file("工作/项目/dist/报价.dmg"), inner = try world.file("工作/项目/dist/里/报价深.js"), plain = try world.file("工作/项目/普通/报价普通.md")
        try world.remember("工作"); try await resume(); #expect(await scanned())
        world.spotlight.turnOff()
        let folder = world.root + "/工作/项目"
        #expect(await found("\(folder)/target/报价") == [deep])
        #expect(await found("\(folder)/target/甲/报价") == [deep])
        #expect(await found("\(folder)/dist/报价") == [top, inner])
        #expect(await found("\(folder)/普通/报价") == [plain])
        #expect(await found("\(folder)/报价") == [top, plain])   // 从外面找，规则照旧
    }

    /// 系统搜索关着，全靠独立索引与当场往下找。
    @Test func 真的链接_指向文件夹的能进_指向应用的归应用_断掉的归文件() async throws {
        try world.file("工作/实际/报价.md"); try world.file("工作/里/助手.app/Contents/Info.plist")
        let work = world.root + "/工作"
        for (name, target) in [("链接夹", "实际"), ("链接用.app", "里/助手.app"), ("链接断", "没有这个")] { try FileManager.default.createSymbolicLink(atPath: "\(work)/\(name)", withDestinationPath: target) }
        try world.remember("工作"); try await resume(); #expect(await scanned())
        world.spotlight.turnOff()
        let answer = world.ask("链接"); #expect(await soon { answer.isDone })
        #expect(answer.ids("files") == ["\(work)/链接断", "\(work)/链接夹"] && answer.row("\(work)/链接断")?.category == .files && answer.row("\(work)/链接夹")?.category == .folders)
        #expect(answer.row("\(work)/链接断")?.enter == nil && answer.row("\(work)/链接夹")?.enter != nil)
        #expect(await found("\(work)/链接夹/") == ["\(work)/实际/报价.md"])
        let here = world.ask("\(work)/链接"); #expect(await soon { here.isDone })
        #expect(here.row("\(work)/链接用.app")?.category == .apps && here.row("\(work)/链接夹")?.category == .folders && here.row("\(work)/链接断")?.category == .files)
        let apps = world.ask("\(work)/助手", only: .apps); #expect(await soon { apps.isDone })
        #expect(apps.ids("files") == ["\(work)/里/助手.app"])
    }

    // MARK: 后台（第 3 项）

    @Test func 启动后接着听已添加的目录_没人搜索也跟得上() async throws {
        try world.file("工作/甲方.txt"); try world.remember("工作")
        #expect(bench.instance(FilesComponent.self) == nil)
        try await resume(); #expect(await scanned() && world.index?.roots.first?.isWatched == true)
        let fresh = try world.file("工作/新来的.txt")
        #expect(await soon { world.index?.roots.first?.count == 2 })
        #expect(await found("新来的") == [fresh])
        try FileManager.default.removeItem(atPath: fresh)
        #expect(await soon { world.index?.roots.first?.count == 1 })
        #expect(await found("新来的").isEmpty)
    }
    @Test func 设置里加目录马上开始扫_组件没建过实例也一样() async throws {
        let file = try world.file("资料/样张.txt"), context = bench.settingsContext(for: "search.files"), model = FoldersModel(context: context)
        model.start(); defer { model.stop(); context.close() }
        #expect(bench.instance(FilesComponent.self) == nil)
        world.fakes.files.onPick = { [world] _ in URL(filePath: world.root + "/资料") }
        model.add(); model.choose(); await model.work?.value
        #expect(model.draft?.folder?.title == "资料"); model.commit()
        #expect(await scanned() && model.isLive)
        #expect(await soon { model.rows.map(\.count) == [1] })
        #expect(await found("样张") == [file])
    }
    /// A14 的样例：从在设置里选目录一路走到打开，全程没有系统搜索可用。
    @Test func 系统索引不可用_选定目录后独立查到PixPin() async throws {
        let file = try world.file("资料/截图工具/PixPin.md"); try world.file("资料/别的.md"); world.spotlight.turnOff()
        let before = world.ask("PixPin")
        #expect(await soon { before.isDone } && before.ids("files").isEmpty)
        #expect(before.batches["files"]?.last?.notices.map(\.text) == ["选几个文件夹，就能按名称找文件\n只记文件名，不记正文。开发缓存会自动略过。会收录 Spotlight 里排除的位置。"])
        let context = bench.settingsContext(for: "search.files"), model = FoldersModel(context: context)
        model.start(); defer { model.stop(); context.close() }
        world.fakes.files.onPick = { [world] _ in URL(filePath: world.root + "/资料") }
        model.add(); model.choose(); await model.work?.value
        #expect(model.draft?.folder?.title == "资料"); model.commit()
        #expect(await scanned())
        for text in ["PixPin.md", "pixpin", "截图工具/PixPin", "PixPin ext:md"] { #expect(await found(text) == [file], "\(text)") }
        let answer = world.ask("PixPin")
        #expect(await soon { answer.isDone })
        guard case .run(let open)? = answer.row(file)?.actions.first?.effect else { Issue.record("没有打开"); return }
        try await open()
        #expect(world.fakes.files.opened == [URL(filePath: file)] && world.spotlight.searches.isEmpty && world.spotlight.probes > 0)
    }
    @Test func 目录移走又移回_打开设置页就接着用() async throws {
        let file = try world.file("资料/样张.txt"), manager = FileManager.default
        try world.remember("资料")
        try manager.moveItem(atPath: world.root + "/资料", toPath: world.root + "/搬走")
        try await resume(); #expect(await soon { world.displays == [.missing] })
        try manager.moveItem(atPath: world.root + "/搬走", toPath: world.root + "/资料")
        let context = bench.settingsContext(for: "search.files"), model = FoldersModel(context: context)
        #expect(world.displays == [.missing])
        model.start(); defer { model.stop(); context.close() }
        #expect(await scanned())
        #expect(await found("样张") == [file])
    }

    // MARK: 关掉、清除、空闲

    @Test func 关掉后监听_查询_缓存都放掉_索引与清单留着_再开接着用() async throws {
        let file = try world.file("工作/甲方.txt"); try world.app("甲方助手"); try world.remember("工作")
        try await resume(); #expect(await scanned())
        world.spotlight.hold()
        let answer = world.ask("甲方")
        #expect(await soon { world.spotlight.searches.count == 1 && answer.batches["apps"]?.last?.isFinal == true } && !world.held.isEmpty)
        try await bench.runtime.disable(["search.files", "search.apps"])
        #expect(world.held.isEmpty && world.spotlight.ended == 1 && world.center.searchSources.isEmpty)
        #expect(bench.instance(FilesComponent.self) == nil && world.library != nil && world.files.roots.count == 1)
        world.spotlight.hold(false)
        // 关着时盘上的改动没人看，再开时补上。
        let late = try world.file("工作/甲方二.txt")
        try bench.runtime.enable(["search.files"])
        try await resume(); #expect(await soon { world.index?.roots.first?.count == 2 })
        #expect(await found("甲方") == [file, late])
    }
    @Test func 清除目录索引_先问_取消不动_清完照清单重扫_开关不变() async throws {
        let file = try world.file("工作/甲方.txt"); try world.remember("工作"); try await resume(); #expect(await scanned())
        let old = try FileManager.default.attributesOfItem(atPath: #require(world.library).path)[.systemFileNumber] as? Int
        await #expect(throws: ActionError.cancelled) { try await self.bench.run("search.files.clearIndex", from: .settings) }
        #expect(world.fakes.prompts.asked.map(\.title) == ["清除目录索引？"] && world.fakes.prompts.asked[0].detail?.hasSuffix("下次搜索要重新扫描 1 个目录，文件不受影响。") == true)
        #expect(try FileManager.default.attributesOfItem(atPath: #require(world.library).path)[.systemFileNumber] as? Int == old)
        world.fakes.prompts.answer = { _ in Answer(button: "clear") }
        try await bench.run("search.files.clearIndex", from: .settings)
        #expect(await scanned() && bench.runtime.isOn("search.files") && world.files.roots.count == 1)
        #expect(try FileManager.default.attributesOfItem(atPath: #require(world.library).path)[.systemFileNumber] as? Int != old)
        #expect(await found("甲方") == [file])
    }
    @Test func 索引删不掉时清除算失败_旧的还在_重试接着用不会悄悄清掉() async throws {
        let file = try world.file("工作/甲方.txt"); try world.remember("工作"); try await resume(); #expect(await scanned())
        let library = try #require(world.library).path
        func id() -> Int? { try? FileManager.default.attributesOfItem(atPath: library)[.systemFileNumber] as? Int }
        func lock(_ isOn: Bool) throws { try FileManager.default.setAttributes([.immutable: isOn], ofItemAtPath: library) }
        let old = try #require(id())
        world.fakes.prompts.answer = { _ in Answer(button: "clear") }
        try lock(true); defer { try? lock(false) }
        await #expect(throws: ActionError.failed(.file, "目录索引删不掉")) { try await self.bench.run("search.files.clearIndex", from: .settings) }
        #expect(id() == old && world.displays == [.failed] && world.files.roots.count == 1)
        try lock(false)
        try await bench.run("search.files.refresh", from: .settings, input: .text("\(world.files.roots[0].id)"))
        #expect(await scanned() && id() == old); #expect(await found("甲方") == [file])
        try await bench.run("search.files.clearIndex", from: .settings)
        #expect(await scanned() && id() != old); #expect(await found("甲方") == [file])
    }
    @Test func 打开过的下次排在同级的前面_记次数不动索引库_不记输入的字() async throws {
        let short = try world.file("工作/甲方.txt"), long = try world.file("工作/甲方的最终版.txt"), app = try world.app("甲方助手"), other = try world.app("甲方通")
        try world.remember("工作"); try await resume(); #expect(await scanned())
        let first = world.ask("甲")
        #expect(await soon { first.isDone } && first.ids("files") == [short, long] && first.ids("apps") == [other, app])
        func stamps() throws -> [Date?] { try ["", "-wal"].map { try FileManager.default.attributesOfItem(atPath: #require(world.library).path + $0)[.modificationDate] as? Date } }
        let before = try stamps()
        for id in [long, app] {
            guard case .run(let open)? = first.row(id)?.actions.first?.effect else { Issue.record("没有打开"); return }
            try await open()
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(try stamps() == before && world.index?.isIdle == true)
        let next = world.ask("甲")
        #expect(await soon { next.isDone } && next.ids("files") == [long, short] && next.ids("apps") == [app, other])
        let blank = world.ask("", only: .files)
        #expect(await soon { blank.batches["files"]?.last?.isFinal == true } && blank.ids("files") == [long])
        try FileManager.default.removeItem(atPath: long); try world.file("工作/甲方的最终版.txt")   // 文件号变了，位置没变
        let saved = world.ask("", only: .files)
        #expect(await soon { saved.batches["files"]?.last?.isFinal == true } && saved.ids("files") == [long])
        try FileManager.default.removeItem(atPath: long); try FileManager.default.createDirectory(atPath: long, withIntermediateDirectories: false)
        let gone = world.ask("", only: .files)
        #expect(await soon { gone.batches["files"]?.last?.isFinal == true } && gone.ids("files").isEmpty)
        #expect(world.files.roots.count == 1 && world.files.opens.ranks().recent.map(\.path) == [long])
    }
    @Test func 没有查询就不读应用文件夹_不问系统搜索_监听闲着不写库() async throws {
        try world.file("工作/甲方.txt"); try world.app("甲方助手"); try world.remember("工作")
        try await resume(); #expect(await scanned())
        for source in ["apps", "files"] {
            let blank = world.center.search(source, SearchRequest(session: UUID(), text: " "), update: { _ in }); await blank?.value
        }
        func stamps() throws -> [Date?] { try ["", "-wal"].map { try FileManager.default.attributesOfItem(atPath: #require(world.library).path + $0)[.modificationDate] as? Date } }
        let before = try stamps()
        try await Task.sleep(for: .milliseconds(600))
        #expect(try stamps() == before && world.index?.isIdle == true)
        #expect(world.apps.listed.isEmpty && world.spotlight.probes == 0 && world.spotlight.searches.isEmpty)
    }
}
