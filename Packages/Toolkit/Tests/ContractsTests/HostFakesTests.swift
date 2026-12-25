import Contracts
import Foundation
import Selection
import Testing
import ToolkitTestSupport

/// 用到全部宿主能力的组件。领到什么由测试直接拿去用。
@MainActor private final class Guest: Component {
    nonisolated static let manifest = ComponentManifest(id: "guest", title: "用户", enabledByDefault: true, actions: [ActionDescriptor(id: "guest.go", title: "执行")],
        optional: [Capability.prompts.id, Capability.notices.id, Capability.reveal.id, Capability.files.id, Capability.shortcuts.id, Capability.permissions.id,
                   Capability.dataFolder.id, Capability.preferences.id, Capability.curtain.id, Capability.fileWork.id], permissions: [.microphone: "听写"], settingsVersion: 2)
    let owner: Owner, prompts: any Prompts, notices: any Notices, reveal: any Revealing, files: any FileAccess, work: any FileWork
    let shortcuts: any Shortcuts, permissions: any PermissionGate, folder: any DataFolder, preferences: any Preferences
    init(context: ComponentContext) throws(ActionError) {
        owner = context.owner
        prompts = try context.service(.prompts); notices = try context.service(.notices); reveal = try context.service(.reveal); files = try context.service(.files); work = try context.service(.fileWork)
        shortcuts = try context.service(.shortcuts); permissions = try context.service(.permissions)
        folder = try context.service(.dataFolder); preferences = try context.service(.preferences)
    }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}            // 故意什么也不清理
}
private let question = Question(title: "清除？", choice: .init(label: "范围", options: [.init(id: "all", title: "全部"), .init(id: "old", title: "旧的")], selected: "old"),
                                buttons: [.init(id: "ok", title: "清除", role: .destructive), .init(id: "no", title: "取消", role: .cancel)])

@MainActor @Suite struct 宿主能力替身 {
    let bench = Bench(plugin: "test", Guest.self)
    var fakes: HostFakes { bench.fakes }
    private func start() async throws -> Guest {
        bench.addHostServices()
        try await bench.run("guest.go")
        return try #require(bench.instance(Guest.self))
    }

    @Test func 询问按测试给的答案返回_取消与停用都算按了取消() async throws {
        let guest = try await start()
        #expect(await guest.prompts.ask(question) == Answer(button: "no", choice: "old"))
        fakes.prompts.answer = { _ in Answer(button: "ok", choice: "all") }
        #expect(await guest.prompts.ask(question) == Answer(button: "ok", choice: "all"))
        fakes.prompts.window = Gate()
        let cancelled = Task { await guest.prompts.ask(question) }
        #expect(await eventually { fakes.prompts.asked.count == 3 })
        cancelled.cancel()
        #expect(await cancelled.value.button == "no")
        let left = Task { await guest.prompts.ask(question) }
        #expect(await eventually { fakes.prompts.asked.count == 4 })
        try await bench.runtime.disable(["guest"])
        #expect(await left.value.button == "no")
        #expect(await guest.prompts.ask(question).button == "no" && fakes.prompts.asked.count == 4)
    }

    @Test func 主按钮兼作Esc时_取消与停用按它返回() async throws {
        let guest = try await start(), broke = Question(title: "窗口关闭，录制停了", icon: .init("exclamationmark.triangle", tone: .failure),
                                                        buttons: [.init(id: "drop", title: "放弃", role: .destructive), .init(id: "see", title: "查看", role: .primary, isEscape: true)])
        #expect(await guest.prompts.ask(broke) == Answer(button: "see") && fakes.prompts.asked.last?.icon?.symbol == "exclamationmark.triangle")
        fakes.prompts.answer = { _ in Answer(button: "drop") }
        #expect(await guest.prompts.ask(broke).button == "drop")
    }

    @Test func 组件没清理就停用_提示与占用都收走() async throws {
        let guest = try await start()
        var pressed = 0
        guest.notices.show(Notice(title: "甲", key: "k"), onButton: nil)
        guest.notices.show(Notice(title: "乙", button: "撤销", key: "k")) { pressed += 1 }
        guest.notices.show(Notice(title: "丙", stays: true), onButton: nil)
        #expect(fakes.notices.visible.map(\.title) == ["乙", "丙"] && fakes.notices.shown.count == 3)
        #expect(fakes.notices.press("撤销") && pressed == 1 && !fakes.notices.press("没有"))
        #expect(fakes.notices.visible.map(\.title) == ["丙"])                                      // 按了就收起
        guest.notices.show(Notice(title: "丁"), onButton: nil)
        fakes.notices.expire()
        #expect(fakes.notices.visible.map(\.title) == ["丙"])
        let pause = guest.shortcuts.pauseGlobalKeys(), second = guest.shortcuts.pauseGlobalKeys()
        #expect(fakes.shortcuts.pauseCount == 2)
        second.cancel()
        #expect(fakes.shortcuts.pauseCount == 1)

        try await bench.runtime.disable(["guest"])
        #expect(fakes.notices.visible.isEmpty && fakes.shortcuts.pauseCount == 0)
        pause.cancel()
        guest.notices.show(Notice(title: "迟到"), onButton: nil); guest.reveal.reveal(.running)
        guest.shortcuts.isOwnPaused = true; _ = guest.shortcuts.pauseGlobalKeys()
        #expect(fakes.notices.shown.count == 4 && fakes.reveal.targets.isEmpty && fakes.shortcuts.paused.isEmpty && fakes.shortcuts.pauseCount == 0)
        #expect(throws: ActionError.disabled("guest")) { try guest.folder.url(.cache) }
        await #expect(throws: ActionError.disabled("guest")) { try await guest.files.open(URL(filePath: "/dev/null")) }
        await #expect(throws: ActionError.disabled("guest")) { try await guest.permissions.request(.microphone) }
    }

    /// 与正式实现 `SystemNotices` 的约定相同（F07）。
    @Test func 按提示上的按钮_先收起再执行_常驻的不收() {
        let notices = FakeNotices(), door = notices.service(for: Owner(component: "guest", ledger: Ledger()))
        door.show(Notice(title: "只还原了位置", button: "重试", key: "k")) { door.show(Notice(title: "已还原", key: "k"), onButton: nil) }
        #expect(notices.press("重试") && notices.visible.map(\.title) == ["已还原"])
        var pressed = 0
        door.show(Notice(title: "收藏占满了", button: "管理收藏", stays: true, key: "full")) { pressed += 1 }
        #expect(notices.press("管理收藏") && notices.press("管理收藏") && pressed == 2 && notices.visible.count == 2)
        door.dismiss(key: "full")
        #expect(notices.visible.map(\.title) == ["已还原"])
    }

    @Test func 提示只收起自己这个组件的() {
        let ledger = Ledger(), notices = FakeNotices(), first = ledger.hostLease(), guest = Owner(component: "guest", ledger: ledger)
        notices.service(for: first.owner).show(Notice(title: "宿主的", key: "k"), onButton: nil)
        notices.service(for: guest).show(Notice(title: "组件的", key: "k"), onButton: nil)
        notices.service(for: guest).dismiss(key: "k")
        #expect(notices.visible.map(\.title) == ["宿主的"])
        first.end()
        #expect(notices.visible.isEmpty)
    }

    /// 与正式实现 `SystemNotices` 的约定相同（F07）。
    @Test func 停用前的旧实例收不掉新实例的提示_两扇设置区同名互不影响() {
        let ledger = Ledger(), notices = FakeNotices(), old = Owner(component: "guest", epoch: 1, ledger: ledger), new = Owner(component: "guest", epoch: 2, ledger: ledger)
        let late = notices.service(for: old), current = notices.service(for: new)
        old.revoke()
        current.show(Notice(title: "新的", stays: true, key: "k"), onButton: nil)
        late.dismiss(key: "k")
        #expect(notices.visible.map(\.title) == ["新的"])
        current.dismiss(key: "k")
        #expect(notices.visible.isEmpty)

        let first = ledger.hostLease(), second = ledger.hostLease()
        notices.service(for: first.owner).show(Notice(title: "甲区的", stays: true, key: "k"), onButton: nil)
        notices.service(for: second.owner).show(Notice(title: "乙区的", stays: true, key: "k"), onButton: nil)
        #expect(notices.visible.map(\.title) == ["甲区的", "乙区的"])
        notices.service(for: second.owner).dismiss(key: "k")
        #expect(notices.visible.map(\.title) == ["甲区的"])
    }

    @Test func 文件面板_取消_写失败_写成() async throws {
        let guest = try await start(), files = fakes.files
        await #expect(throws: ActionError.cancelled) { try await guest.files.pick(FilePick(kind: .folder)) }
        files.onPick = { _ in URL(filePath: "/tmp") }
        #expect(try await guest.files.pick(FilePick(kind: .folder)) == FileRef(URL(filePath: "/tmp"), grant: .openPanel) && files.picks.count == 2)

        var chosen = 0
        func save(_ text: String) async throws(ActionError) -> FileRef {
            try await guest.files.save(suggestedName: "记录.txt", type: "public.plain-text", onChosen: { chosen += 1 }) { try Data(text.utf8).write(to: $0) }
        }
        let saved = try await save("甲")
        #expect(try String(contentsOf: saved.url, encoding: .utf8) == "甲" && saved.grant == .ownExport && chosen == 1)
        files.error = .failed(.diskFull, "空间不够")
        await #expect(throws: ActionError.failed(.diskFull, "空间不够")) { try await save("乙") }
        #expect(try String(contentsOf: saved.url, encoding: .utf8) == "甲")                     // 失败不碰原来的
        files.error = nil
        _ = try await save("丙")
        #expect(try String(contentsOf: saved.url, encoding: .utf8) == "丙")
        #expect(try FileManager.default.contentsOfDirectory(atPath: files.folder.path) == ["记录.txt"])
        files.onSave = { _ in nil }
        await #expect(throws: ActionError.cancelled) { try await save("丁") }
        #expect(chosen == 3 && files.names.count == 4 && files.saved.count == 2)

        files.panel = Gate()
        let open = Task { () -> ActionError? in do throws(ActionError) { _ = try await guest.files.pick(FilePick(kind: .application)); return nil } catch { return error } }
        #expect(await eventually { files.picks.count == 3 })
        open.cancel()
        #expect(await open.value == .cancelled)
        try await guest.files.open(saved.url); guest.files.reveal([saved.url]); guest.files.preview(saved.url)
        #expect(files.opened == [saved.url] && files.revealed == [[saved.url]] && files.previewed == [saved.url])
    }

    /// 写到一半时停住，取消或停用之后再放行：都不替换、不留半成品，与正式实现一致。
    @Test func 写入中取消或停用_不碰原来的文件() async throws {
        let guest = try await start(), files = fakes.files, gate = Gate()
        func save(_ text: String, _ gate: Gate?) -> Task<ActionError?, Never> {
            Task {
                do throws(ActionError) {
                    _ = try await guest.files.save(suggestedName: "记录.txt", type: "public.plain-text", onChosen: {}) {
                        try Data(text.utf8).write(to: $0)
                        await gate?.wait()
                    }
                    return nil
                } catch { return error }
            }
        }
        func untouched() throws -> Bool {
            try FileManager.default.contentsOfDirectory(atPath: files.folder.path) == ["记录.txt"]
                && String(contentsOf: files.folder.appending(path: "记录.txt"), encoding: .utf8) == "旧" && files.saved.count == 1
        }
        #expect(await save("旧", nil).value == nil)

        let cancelled = save("新", gate)
        #expect(await eventually { gate.arrivals == 1 } && bench.ledger.entries(of: "guest").count == 1)
        cancelled.cancel()
        gate.open()
        #expect(await cancelled.value == .cancelled)
        #expect(try untouched() && bench.ledger.entries().isEmpty)

        let second = Gate(), left = save("新", second)
        #expect(await eventually { second.arrivals == 1 })
        // 没等写完就停用，账上有余：正式实现会这样报，替身也要报得出来。
        await #expect(throws: ActionError.self) { try await bench.runtime.disable(["guest"]) }
        second.open()
        #expect(await left.value == .disabled("guest"))
        #expect(try untouched() && bench.ledger.entries().isEmpty)
    }

    /// 与正式实现 `SystemFileWork` 的约定相同（T06）。
    @Test func 文件操作真的动手_认得准才动_不覆盖_废纸篓是自己的() async throws {
        let guest = try await start(), work = fakes.fileWork, folder = fakes.files.folder, manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        func write(_ name: String) throws -> FileStamp {
            try Data(name.utf8).write(to: folder.appending(path: name))
            return try #require(FakeFileWork.stamp(folder.appending(path: name)))
        }
        func names() throws -> [String] { try manager.contentsOfDirectory(atPath: folder.path).sorted() }
        let old = try write("a"), other = try write("b"), place = folder.appending(path: "c")
        await #expect(throws: ActionError.self) { try await guest.work.move(old, to: other.url) }
        let moved = try await guest.work.move(old, to: place)
        #expect(moved == FileMove(file: FileStamp(url: place, device: old.device, inode: old.inode)))
        await #expect(throws: ActionError.failed(.file, "文件不在原处了")) { try await guest.work.trash(old) }
        await #expect(throws: ActionError.self) { try await guest.work.trash(FileStamp(url: place, device: old.device, inode: other.inode)) }
        // 这几样正式实现动手前就停下，替身不能放过。
        await #expect(throws: ActionError.failed(.file, "「c」已经在这里了")) { try await guest.work.move(moved.file, to: place) }
        let box = folder.appending(path: "夹"), link = folder.appending(path: "绕"), inside = ActionError.failed(.file, "不能放进它自己里面")
        try manager.createDirectory(at: box.appending(path: "里"), withIntermediateDirectories: true)
        try manager.createSymbolicLink(at: link, withDestinationURL: box.appending(path: "里"))
        let whole = try #require(FakeFileWork.stamp(box))
        for to in [box.appending(path: "副本"), link.appending(path: "副本")] {
            await #expect(throws: inside) { try await guest.work.move(whole, to: to) }
            await #expect(throws: inside) { try await guest.work.copy(whole, to: to) }
        }
        #expect(try manager.subpathsOfDirectory(atPath: box.path) == ["里"])
        try manager.removeItem(at: link); try manager.removeItem(at: box)
        let late = Task { withUnsafeCurrentTask { $0?.cancel() }; return try await guest.work.trash(moved.file) }
        await #expect(throws: ActionError.cancelled) { try await late.value }
        #expect(try names() == ["b", "c"])
        let gone = try await guest.work.trash(moved.file)
        #expect(try names() == ["b"] && gone.url.path.hasPrefix(work.trashFolder.path))
        #expect(try await guest.work.move(gone, to: old.url).file == old)                          // 撤销
        work.keepsOriginal = true
        #expect(try await guest.work.move(old, to: place).original == old)
        #expect(try names() == ["a", "b", "c"])
        _ = try await guest.work.copy(old, to: folder.appending(path: "d"))
        #expect(work.events == [.move(old.url, to: place), .trash(place), .move(gone.url, to: old.url), .move(old.url, to: place), .copy(old.url, to: folder.appending(path: "d"))])

        work.working = Gate()
        let copying = Task { () -> ActionError? in do throws(ActionError) { _ = try await guest.work.copy(old, to: folder.appending(path: "e")); return nil } catch { return error } }
        #expect(await eventually { work.working?.arrivals == 1 })
        copying.cancel()
        #expect(await copying.value == .cancelled)
        #expect(try names() == ["a", "b", "c", "d"])
    }

    @Test func 交给别的应用的只记录_分享停在菜单开着() async throws {
        let guest = try await start(), work = fakes.fileWork, file = URL(filePath: "/没有/a.txt"), app = URL(filePath: "/没有/编辑.app")
        #expect(guest.work.applications(toOpen: file).isEmpty)
        work.applications = { _ in [app] }
        #expect(guest.work.applications(toOpen: file) == [app])
        try await guest.work.open(file, with: app); try await guest.work.openTerminal(at: file, with: nil); try await guest.work.showInfo(file)
        #expect(work.events == [.open(file, with: app), .terminal(file, with: nil), .info(file)])
        work.error = .failed(.file, "打不开")
        await #expect(throws: ActionError.failed(.file, "打不开")) { try await guest.work.open(file, with: app) }
        work.error = nil; work.menu = Gate()
        let sharing = Task { () -> ActionError? in do throws(ActionError) { try await guest.work.share(file); return nil } catch { return error } }
        #expect(await eventually { work.menu?.arrivals == 1 } && work.events.count == 3)
        work.menu?.open()
        #expect(await sharing.value == nil && work.events.last == .share(file))
        try await bench.runtime.disable(["guest"])
        await #expect(throws: ActionError.disabled("guest")) { try await guest.work.showInfo(file) }
        #expect(guest.work.applications(toOpen: file).isEmpty)
    }

    @Test func 全局键的查询与整体暂停() async throws {
        let guest = try await start(), keys = fakes.shortcuts
        var sent = 0
        let token = guest.shortcuts.changes.observe { sent += 1 }
        #expect(guest.shortcuts.combo(for: "guest.go") == nil)
        keys.combos = ["guest.go": KeyCombo(36)]
        #expect(guest.shortcuts.combo(for: "guest.go") == KeyCombo(36) && !guest.shortcuts.isOwnPaused && sent == 1)
        guest.shortcuts.isOwnPaused = true
        #expect(guest.shortcuts.combo(for: "guest.go") == nil && keys.paused == ["guest"] && sent == 2)
        token.cancel()
    }

    @Test func 权限只放行清单里写了用途的_取消与停用不等答复() async throws {
        let guest = try await start(), access = bench.permissions
        await #expect(throws: ActionError.notAccepted) { try await guest.permissions.request(.screenCapture) }
        #expect(try await guest.permissions.request(.microphone) && access.asked.isEmpty)         // 已经给了就不再问
        access.granted = []
        #expect(try await !guest.permissions.request(.microphone) && guest.permissions.wasAsked(.microphone))
        #expect(fakes.permissions.reasons == ["听写"])
        let gate = Gate()
        access.onRequest = { _ in await gate.wait(); return true }
        func ask() -> Task<ActionError?, Never> {
            Task { do throws(ActionError) { _ = try await guest.permissions.request(.microphone); return nil } catch { return error } }
        }
        let cancelled = ask()
        #expect(await eventually { gate.arrivals == 1 })
        cancelled.cancel()
        #expect(await cancelled.value == .cancelled)
        let left = ask()
        #expect(await eventually { gate.arrivals == 2 })
        try await bench.runtime.disable(["guest"])
        #expect(await left.value == .cancelled)
        gate.open()
        #expect(await eventually { guest.permissions.isGranted(.microphone) })
    }

    @Test func 数据目录按组件与类分开_只有本人能进() async throws {
        let guest = try await start(), url = try guest.folder.url(.cache)
        #expect(url.path.hasSuffix("/guest/cache"))
        #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o700)
        #expect(fakes.folders.existing(.cache, of: "guest") == url && fakes.folders.existing(.content, of: "guest") == nil)
    }

    @Test func 可以不登记其中几项() async throws {
        bench.addHostServices(without: [Capability.notices.id])
        await #expect(throws: ActionError.missing("host.notices")) { try await bench.run("guest.go") }
    }

    @Test func 设置区与组件看到同一份_关着也能用_关闭后作废() async throws {
        let context = bench.settingsContext(for: "guest")
        #expect(context.isEnabled && context.liveInstance() == nil && context.folder(.content) == nil)
        try context.preferences.save(7)
        context.shortcuts.isOwnPaused = true
        let kept = try fakes.folders.make(.content, for: "guest")
        #expect(context.folder(.content) == kept && bench.runtime.liveInstance(of: "guest") == nil)

        let guest = try await start()
        #expect(try guest.preferences.load(Int.self) { _, _ in 0 } == 7 && guest.shortcuts.isOwnPaused && context.liveInstance() === guest)
        #expect(try guest.folder.url(.content) == kept)

        var sent = 0
        let token = context.changes.observe { sent += 1 }
        try await bench.runtime.disable(["guest"])
        #expect(sent > 0 && !context.isEnabled && context.liveInstance() == nil)
        fakes.prompts.window = Gate()
        let curtain = try context.service(.curtain), asking = Task { await context.prompts.ask(question) }
        #expect(curtain === bench.curtain)
        context.reveal.reveal(.component("guest"))
        #expect(await eventually { !fakes.prompts.asked.isEmpty })
        context.close(); context.close()
        #expect(await asking.value.button == "no" && bench.ledger.entries().isEmpty)
        context.reveal.reveal(.general)
        #expect(fakes.reveal.targets == [.component("guest")])
        #expect(throws: ActionError.disabled(.host)) { try context.service(.curtain) }
        token.cancel()
    }
}

@Suite struct 询问的Esc {
    typealias Button = Question.Button
    private func escape(_ buttons: Button...) -> String? { Question(title: "", buttons: buttons).escape?.id }
    private let no = Button(id: "no", title: "取消", role: .cancel), go = Button(id: "go", title: "好", role: .primary), other = Button(id: "other", title: "别的")
    private let see = Button(id: "see", title: "查看", role: .primary, isEscape: true), drop = Button(id: "drop", title: "放弃", role: .destructive)

    @Test func 平时是唯一的取消按钮() {
        #expect(escape(no) == "no" && escape(no, go) == "no" && escape(other, no, go) == "no")
        #expect(escape() == nil && escape(go) == nil && escape(go, other) == nil && escape(no, no) == nil && escape(other, other, no, go) == nil)
    }
    @Test func 两个按钮时可以是主按钮() {
        #expect(escape(drop, see) == "see" && escape(other, see) == "see")
        #expect(escape(see) == nil && escape(no, see) == nil && escape(other, drop, see) == nil && escape(see, see) == nil)   // 只有一个、已有取消、三个、两个都是
    }
    /// 会丢内容的那一侧永远不能是 Esc。
    @Test(arguments: [Button.Role.destructive, .normal, .cancel]) func 别的角色不能写(_ role: Button.Role) {
        #expect(escape(Button(id: "x", title: "放弃", role: role, isEscape: true), go) == nil)
    }
}

@MainActor @Suite struct 选图与选区的替身 {
    /// 只会老办法的替身：两样新加的都有默认值。
    private final class Old: ImageFiles {
        let owner: Owner
        init(_ owner: Owner) { self.owner = owner }
        func pick() async throws(ActionError) -> ImageRef { try ImageRef(copying: TestImage.make(), scale: 1, owner: owner) }
        func load(_ file: FileRef) async throws(ActionError) -> ImageRef { throw .cancelled }
        func save(_ image: ImageRef, suggestedName: String) async throws(ActionError) -> FileRef { throw .cancelled }
        func save(_ image: ImageRef, suggestedName: String, onChosen: @escaping @MainActor () -> Void) async throws(ActionError) -> FileRef { throw .cancelled }
    }
    @Test func 选图带回文件名_没选是取消_老替身给空名() async throws {
        let ledger = Ledger(), files = FakeImageFiles(); files.owner = ledger.host
        await #expect(throws: ActionError.cancelled) { _ = try await files.pickNamed() }
        await #expect(throws: ActionError.cancelled) { _ = try await files.pick() }
        files.picked = URL(filePath: "/tmp/没有这个文件夹/收据.png")
        let picked = try await files.pickNamed(), plain = try await files.pick(), old = try await Old(ledger.host).pickNamed()
        #expect(picked.name == "收据.png" && picked.image.width == plain.width && old.name.isEmpty)
        [picked.image, plain, old.image].forEach { $0.release() }
    }
    @Test func 选区替身的拖动由测试拨() {
        let selection = FakeSelection()
        #expect(!selection.isDragging); selection.isDragging = true; #expect((selection as any SelectionSession).isDragging)
    }
}
