import Contracts
import Foundation
@testable import SearchCommon
@testable import SearchIndex
import Testing
import ToolkitTestSupport

/// 内置规则接进索引：扫描、监听、升级、单独添加。都在内存里的磁盘上做；每次对照都连同「略过」的记号一起比（见 `IndexBench.matches`）。
@MainActor @Suite struct 索引略过开发缓存 {
    let bench = IndexBench(), work = "/资料/工作"
    var world: World { bench.world }
    private static let tag = "Signature: 8a477f597d28d172789f06886806bc55\n"
    private func make(_ paths: String...) { for path in paths { world.make(work + "/" + path) } }
    private func remove(_ path: String) { world.remove(work + "/" + path) }
    private func has(_ path: String) throws -> Bool { try bench.stored().contains(work + "/" + path) }
    private func skipped() throws -> Set<String> { Set(try bench.rows().skipped.map { String($0.dropFirst(work.count + 1)) }) }
    private func off(_ groups: Set<CacheRule.Group>) { bench.settings.offCacheGroups = groups; bench.index.apply(bench.settings) }

    /// 一条规则的一个写法配一种标志：缓存文件夹在哪里，标志各是哪些文件。
    private struct Case { var folder: String, signs: [String], tagged: String? }
    private static func cases(_ root: String, _ home: String) -> [Case] {
        CacheRule.all.flatMap { rule in
            rule.cases.enumerated().flatMap { item in
                item.element.matches.enumerated().flatMap { match in
                    // 各在各的文件夹里，标志互不相干。
                    let place = "\(root)/例 \(rule.id)-\(item.offset)-\(match.offset)"
                    let signs = item.element.signs.isEmpty ? [Sign()] : item.element.signs
                    return signs.enumerated().map { sign in
                        let own = "\(place)-\(sign.offset)"
                        let folder = switch match.element {
                        case .any: "\(own)/随便"
                        case .name(let name): "\(own)/\(name)"
                        case .prefix(let text): "\(own)/\(text)甲"
                        case .suffix(let text): "\(own)/甲\(text)"
                        case .nested(let parent, let name): "\(own)/\(parent)/\(name)"
                        case .home(let path): "\(home)/\(path.replacing("*", with: "甲 "))"
                        }
                        let parent = (folder as NSString).deletingLastPathComponent
                        return Case(folder: folder, signs: sign.element.beside.map { "\(parent)/\($0)" } + sign.element.inside.map { "\(folder)/\($0)" }, tagged: sign.element.tag.map { "\(folder)/\($0.file)" })
                    }
                }
            }
        }
    }
    /// 同一棵树：一次扫完、先有内容后有标志、先有标志后有内容，再加上逐条问完整路径（系统搜索那一路的问法），四种答案都一样。
    @Test func 规则表每一行_扫描与监听与逐条问路径结论一致() async throws {
        let home = URL.homeDirectory.path, cases = Self.cases(work, home)
        func contents(_ world: World) { for item in cases { world.make(item.folder + "/顶层.txt"); world.make(item.folder + "/里/深.txt") } }
        func signs(_ world: World) { for item in cases { for sign in item.signs { world.make(sign) }; if let file = item.tagged { world.make(file).text = Self.tag; world.change(file) { _ in } } } }
        var answers: [(listed: Set<String>, skipped: Set<String>)] = []
        for order in 0..<3 {
            let bench = IndexBench(), world = bench.world
            world.make(work, .folder); world.make(home, .folder)
            bench.settings.excludes = []   // 点开头的也要看得见
            if order == 0 { contents(world); signs(world) }
            bench.add(work); bench.add(home)
            await bench.settled()
            if order == 1 { contents(world); await bench.settled(); signs(world) }
            if order == 2 { signs(world); await bench.settled(); contents(world) }
            #expect(try await bench.matches())
            let rows = try bench.rows()
            answers.append((Set(rows.listed), Set(rows.skipped)))
            let filter = ExcludeFilter([]), all = world.everything(below: work) + world.everything(below: home)
            let allowed = all.filter { item in filter.allows(item.path, under: item.path.hasPrefix(work) ? work : home, isFolder: item.isFolder, isHidden: { _ in false }, signs: { world.signs($0) }) }
            #expect(Set(allowed.map(\.path)) == answers[order].listed)
            await bench.index.shutdown()
        }
        #expect(answers[0].listed == answers[1].listed && answers[0].listed == answers[2].listed)
        #expect(answers[0].skipped == answers[1].skipped && answers[0].skipped == answers[2].skipped)
        #expect(Set(cases.map(\.folder)).isSubset(of: answers[0].skipped))
        for item in cases {
            let keepsTop = item.folder.hasSuffix("/dist") && !item.folder.contains(".v")
            #expect(answers[0].listed.contains(item.folder + "/顶层.txt") == keepsTop && !answers[0].listed.contains(item.folder + "/里/深.txt"), "\(item.folder)")
        }
    }
    /// 同名、却没有标志的普通文件夹。
    @Test func 没有标志的普通文件夹照收_桌面里的标志不牵连旁边() async throws {
        make("build/报告.pdf", "target/目标.txt", "vendor/供应商.xlsx", "dist/发布/说明.txt", "out/稿.txt", "coverage/保单.pdf", "deps/a.txt", "Library/书.pdf", "obj/a.obj")
        bench.add(work)
        let desktop = URL.homeDirectory.path + "/Desktop"
        for path in ["CMakeCache.txt", "pyvenv.cfg", "package.json", "Cargo.toml", "dist/图.png", "target/甲/乙.txt"] { world.make(desktop + "/" + path) }
        world.make(desktop + "/CACHEDIR.TAG").text = Self.tag
        bench.add(URL.homeDirectory.path)
        #expect(try await bench.matches())
        #expect(try skipped().isEmpty)
        #expect(try await bench.paths("乙") == [desktop + "/target/甲/乙.txt"])
    }

    // MARK: 标志的出现与消失

    @Test func 旁边的标志出现与消失_关掉那一组_里面出现版本库就放开() async throws {
        make("前端/dist/安装包.dmg", "前端/dist/里/深.js", "引擎/target/debug/库.rlib")
        bench.add(work)
        #expect(try await bench.matches())
        #expect(try skipped().isEmpty)
        let row = try id("安装包.dmg")
        make("前端/package.json", "引擎/Cargo.toml")
        #expect(try await bench.matches())
        #expect(try skipped() == ["前端/dist", "引擎/target"] && has("前端/dist/安装包.dmg") && !has("前端/dist/里/深.js") && !has("前端/dist") && !has("引擎/target/debug"))
        #expect(try id("安装包.dmg") == row && bench.index.skipped == [.web: 1, .rust: 1])
        #expect(bench.status(bench.settings.roots[0].id).count == world.expected(work).count)
        off([.web])
        #expect(try await bench.matches())
        #expect(try skipped() == ["引擎/target"] && has("前端/dist/里/深.js") && bench.index.skipped == [.rust: 1])
        off([])
        #expect(try await bench.matches())
        #expect(try skipped().count == 2)
        // 有人在里面建了版本库：那是真的源码。
        make("引擎/target/.git/HEAD")
        #expect(try await bench.matches())
        #expect(try skipped() == ["前端/dist"] && has("引擎/target/debug/库.rlib"))
        remove("引擎/target/.git"); remove("前端/package.json")
        #expect(try await bench.matches())
        #expect(try skipped() == ["引擎/target"] && has("前端/dist/里/深.js"))
        await bench.restart { off([.rust]) }   // 关着时改的开关也生效
        #expect(try await bench.matches())
        #expect(try skipped().isEmpty)
    }
    /// 设置页的「正在核对」凭目录的状态写，所以开关之后它要真的变过去再变回来。
    @Test func 关掉一组_目录先是正在核对_做完数量才变() async throws {
        make("引擎/target/debug/库.rlib", "引擎/Cargo.toml")
        let root = bench.add(work)
        await bench.settled()
        #expect(bench.status(root).display == .current && bench.index.skipped == [.rust: 1])
        var seen: [RootStatus.Display] = []
        let watching = bench.index.changes.observe { seen.append(bench.status(root).display) }
        off([.rust])
        await bench.settled()
        #expect(await bench.until { bench.index.skipped.isEmpty && seen.last == .current })
        #expect(seen.contains(.checking))
        watching.cancel()
    }
    @Test func 里面的标志出现与消失_两段路径_整个文件夹移进来() async throws {
        make("编译/build/a.o", "环境/python/bin/python", "旧的/a.pcm", "游戏/Library/a.bin", "游戏/Assets/图.png")
        world.make("/外面/conda-meta/history"); world.make("/外面/ProjectSettings/ProjectVersion.txt"); world.make("/外面/build/CMakeCache.txt"); world.make("/外面/build/b.o")
        bench.add(work)
        #expect(try await bench.matches())
        make("编译/build/CMakeCache.txt", "旧的/ModuleCache.noindex/b.pcm")
        #expect(try await bench.matches())
        #expect(try skipped() == ["编译/build", "旧的"])
        // 里面后来又有了说明它是源码的文件。
        make("编译/build/CMakeLists.txt", "旧的/甲.xcodeproj/project.pbxproj")
        #expect(try await bench.matches())
        #expect(try skipped().isEmpty)
        remove("编译/build/CMakeLists.txt"); remove("旧的/甲.xcodeproj"); make("环境/python/conda-meta/history")
        #expect(try await bench.matches())
        #expect(try skipped() == ["编译/build", "旧的", "环境/python"])
        remove("编译/build/CMakeCache.txt"); remove("旧的/ModuleCache.noindex"); remove("环境/python/conda-meta/history")
        #expect(try await bench.matches())
        #expect(try skipped().isEmpty)
        // 只有移进来的那个文件夹自己有事件。
        remove("环境/python/conda-meta")
        world.move("/外面/conda-meta", to: work + "/环境/python/conda-meta"); world.move("/外面/ProjectSettings", to: work + "/游戏/ProjectSettings"); world.move("/外面/build", to: work + "/移进来/build")
        make("移进来/a.txt"); world.move("/外面/build", to: work + "/移进来/build")
        #expect(try await bench.matches())
        #expect(try skipped() == ["环境/python", "游戏/Library", "移进来/build"])
        world.move(work + "/环境/python/conda-meta", to: "/外面/conda-meta"); world.move(work + "/游戏/ProjectSettings", to: "/外面/ProjectSettings")
        #expect(try await bench.matches())
        #expect(try skipped() == ["移进来/build"])
    }
    @Test func 内容在前_旁边的标志在后_还要看里面的下级也重判() async throws {
        make("甲/vendor/modules.txt", "甲/vendor/github/a.go", "乙/build/index.html", "丙/out/production/a.class")
        bench.add(work)
        #expect(try await bench.matches())
        make("甲/go.mod", "乙/package.json", "丙/.idea/a.xml")
        #expect(try await bench.matches())
        #expect(try skipped() == ["甲/vendor", "乙/build", "丙/out"])
        remove("甲/go.mod"); remove("乙/package.json"); remove("丙/.idea")
        #expect(try await bench.matches())
        #expect(try skipped().isEmpty)
    }
    @Test func 标签文件认开头的字节_看不到的与云端的当普通文件夹() async throws {
        make("缓存甲/a.o", "缓存乙/a.o", "云端/DerivedData/a.o", "锁着/DerivedData/a.o")
        world.make(work + "/缓存甲/CACHEDIR.TAG").text = Self.tag; world.make(work + "/缓存乙/CACHEDIR.TAG").text = "随便写的"
        world.change(work + "/云端/DerivedData") { $0.isPlaceholder = true }; world.change(work + "/锁着/DerivedData") { $0.isDenied = true }
        bench.add(work)
        #expect(try await bench.matches())
        #expect(try skipped() == ["缓存甲"] && has("云端/DerivedData") && has("锁着/DerivedData") && !world.listed.contains(work + "/云端/DerivedData"))
        world.change(work + "/锁着/DerivedData") { $0.isDenied = false }
        #expect(try await bench.matches())
        #expect(try skipped() == ["缓存甲", "锁着/DerivedData"])
        world.change(work + "/锁着/DerivedData") { $0.isDenied = true }
        #expect(try await bench.matches())
    }
    @Test func 略过的里面一直在变_不写库也不列() async throws {
        make("引擎/Cargo.toml", "引擎/target/debug/a.o", "引擎/src/主.rs")
        bench.add(work)
        #expect(try await bench.matches())
        func heard() throws -> Int64? { try IndexReader.open(in: bench.folder)?.first("select last_event from root") { $0.int(0) } }
        let before = try heard()
        world.forget()
        for index in 0..<10 { make("引擎/target/debug/\(index).o", "引擎/target/debug/构建/\(index)/a.o", "引擎/target/debug/构建/\(index)/CMakeCache.txt"); await bench.settled() }
        #expect(before != nil)
        #expect(try heard() == before)
        #expect(world.listed.isEmpty)
        make("引擎/src/新.rs")
        #expect(try await bench.matches())
        #expect(try heard() != before)
    }

    // MARK: 单独添加

    @Test func 单独添加一个缓存文件夹_里面的都收_外层有没有都一样_移除后重新略过() async throws {
        make("Cargo.toml", "target/build/a.txt", "target/DerivedData/深/b.txt", "target/.git2", "src/主.rs")
        let alone = bench.add(work + "/target")
        #expect(try await bench.matches())
        #expect(try Set(bench.stored()) == Set(["build", "build/a.txt", "DerivedData", "DerivedData/深", "DerivedData/深/b.txt", ".git2"].map { work + "/target/" + $0 }))
        let outer = bench.add(work)
        #expect(try await bench.matches())
        #expect(try skipped().isEmpty && has("src/主.rs") && has("target/DerivedData/深/b.txt"))
        #expect(try await bench.query("b.txt").hits.map(\.root) == [alone])
        make("target/DerivedData/深/c.txt")
        #expect(try await bench.matches())
        #expect(try await bench.paths("c.txt").count == 1)
        bench.remove(alone)
        #expect(try await bench.matches())
        #expect(try skipped() == ["target"] && !(bench.stored().contains { $0.contains("/target") }))
        // 外层先有、已经略过了，再单独添加：不能停在 0 项。
        let again = bench.add(work + "/target")
        #expect(try await bench.matches())
        #expect(await bench.until { bench.status(again).count == 6 + 1 && bench.status(again).display == .current })
        #expect(try skipped().isEmpty)
        bench.pause(true, outer); bench.pause(false, again)
        make("target/DerivedData/深/d.txt")
        #expect(await bench.until { bench.status(again).count == 8 })
    }
    @Test(arguments: ["build/成品", "build/里面/成品"]) func 单独添加的在缓存里面_略过外层时结果不变_移除后一行不剩(_ inner: String) async throws {
        make("\(inner)/图.png", "\(inner)/更深/字.txt", "build/a.o", "setup.py")
        off([.python])
        bench.add(work); let own = bench.add(work + "/" + inner)
        #expect(try await bench.matches())
        let rows = try [id("图.png"), id("字.txt")]
        off([])
        // 从略过那一刻起也没有查不到的时候。
        for _ in 0..<20 { #expect(try await bench.paths("图").count == 1); try await Task.sleep(for: .milliseconds(1)) }
        #expect(try await bench.matches())
        #expect(try skipped() == ["build"] && [id("图.png"), id("字.txt")] == rows && !has("build/a.o"))
        #expect(await bench.until { bench.status(own).count == 3 })
        world.make(work + "/\(inner)/新.png")
        #expect(try await bench.matches())
        bench.remove(own)
        #expect(try await bench.matches())
        #expect(try !bench.stored().contains { $0.contains("/build") })
    }
    /// 系统把一串改动并成外层的一条「自己去看」：外层这时该略过了，分出去的那棵树得自己把没看完的看完。
    @Test func 略过外层的那一次_里面单独添加的也重看到() async throws {
        make("构建/甲/成品/图.png", "构建/甲/成品/旧/a.txt")
        bench.add(work); bench.add(work + "/构建/甲/成品")
        #expect(try await bench.matches())
        world.losesDetails = true
        world.change(work + "/构建/甲/成品/旧", quietly: true) { $0.children["a.txt"] = nil }
        make("构建/ModuleCache.noindex")
        #expect(try await bench.matches())
        #expect(try skipped() == ["构建"] && !has("构建/甲/成品/旧/a.txt") && has("构建/甲/成品/图.png"))
    }
    /// 同上，但外层早已略过，或因为它自己是缓存而不收它：外层重看走不到那里。
    @Test(arguments: [("setup.py", "build/成品"), ("Cargo.toml", "target")]) func 系统只说最外层要重看_分出去的也重看到_暂停着的继续后补上(_ sign: String, _ inner: String) async throws {
        make(sign, "\(inner)/旧/a.txt", "\(inner)/旧/b.txt")
        bench.add(work); let own = bench.add(work + "/" + inner)
        #expect(try await bench.matches())
        world.losesDetails = true; world.losesUpTo = work
        world.change(work + "/\(inner)/旧", quietly: true) { $0.children["a.txt"] = nil }
        make("别处.txt")
        #expect(try await bench.matches())
        #expect(try !has("\(inner)/旧/a.txt") && has("\(inner)/旧/b.txt"))
        bench.pause(true, own); await bench.settled()
        world.change(work + "/\(inner)/旧", quietly: true) { $0.children["b.txt"] = nil }
        make("别处2.txt"); await bench.settled()
        #expect(try has("\(inner)/旧/b.txt"))
        await bench.restart { bench.pause(false, own) }
        #expect(try await bench.matches())
        #expect(try !has("\(inner)/旧/b.txt"))
    }
    @Test func 限定外层目录_里面单独添加的照样查得到_线索从限定的算起() async throws {
        make("setup.py", "a/图.png", "build/里面/成品/图.png", "build/里面/成品/深/图.txt", "build/图.o", "node_modules/图.js")
        off([.python])
        let outer = bench.add(work); bench.add(work + "/build/里面/成品", "成品目录"); bench.add(work + "/node_modules")
        #expect(try await bench.matches())
        func found(_ text: String, _ path: String = "") async throws -> Set<String> { Set(try await bench.paths(text, place: .init(root: outer, path: path)).map { String($0.dropFirst(work.count + 1)) }) }
        let kept: Set = ["a/图.png", "build/里面/成品/图.png", "build/里面/成品/深/图.txt", "node_modules/图.js"]
        #expect(try await found("图") == kept.union(["build/图.o"]))
        off([])
        #expect(try await bench.matches())
        #expect(try await found("图") == kept)
        #expect(try await Set(bench.paths("图").map { String($0.dropFirst(work.count + 1)) }) == kept)
        #expect(try await found("成品") == ["build/里面/成品"])
        #expect(try await found("工作/build/成品目录/图") == ["build/里面/成品/图.png", "build/里面/成品/深/图.txt"])
        #expect(try await found("资料/图").isEmpty)   // 限定以外的上级不算线索
        // 限定在略过的里面：外层没有那一行，也走得到。
        #expect(try await found("图", "build") == ["build/里面/成品/图.png", "build/里面/成品/深/图.txt"])
        #expect(try await found("里面/图", "build/里面") == ["build/里面/成品/图.png", "build/里面/成品/深/图.txt"])
        #expect(try await found("build/图", "build/里面").isEmpty)
        #expect(try await found("图", "build/里面/成品/深") == ["build/里面/成品/深/图.txt"])
        #expect(try await found("图", "a") == ["a/图.png"])
    }
    @Test func 限定外层目录_里面单独添加的还没扫完要说() async throws {
        make("Cargo.toml", "target/图.o", "a/b.txt")
        let outer = bench.add(work)
        #expect(try await bench.matches())
        let inner = bench.add(work + "/target"); bench.pause(true, inner)
        await bench.settled()
        #expect(try await bench.query("图", place: .init(root: outer, path: "")).incomplete == [inner])
        #expect(try await bench.query("图", place: .init(root: outer, path: "a")).incomplete.isEmpty)
    }
    /// 「不查找」里去掉了应用包内部的：看起来是一个文件的文件夹，里面原来收着。
    @Test func 变成第一层照收时_里面的包不再往里收() async throws {
        make("package.json", "dist/说明.rtfd/TXT.rtf", "dist/工程.xcodeproj/a.txt", "dist/b.txt")
        bench.settings.excludes.removeAll { $0 == .packages }
        off([.web]); bench.add(work)
        #expect(try await bench.matches())
        #expect(try has("dist/说明.rtfd/TXT.rtf"))
        off([])
        #expect(try await bench.matches())
        #expect(try has("dist/说明.rtfd") && has("dist/b.txt") && !has("dist/说明.rtfd/TXT.rtf") && !has("dist/工程.xcodeproj/a.txt"))
    }
    @Test func 标志自己是单独添加的缓存_开关规则组时上一级也认得() async throws {
        make("产物/ModuleCache.noindex/里/a.pcm", "产物/b.o")
        world.make(work + "/产物/ModuleCache.noindex/CACHEDIR.TAG").text = Self.tag
        off([.apple]); bench.add(work); bench.add(work + "/产物/ModuleCache.noindex")
        #expect(try await bench.matches())
        #expect(try skipped().isEmpty && has("产物/b.o"))
        off([])
        #expect(try await bench.matches())
        #expect(try skipped() == ["产物"] && has("产物/ModuleCache.noindex/里/a.pcm"))
    }
    @Test func 单独添加的后来才变成缓存_更深的变为搜得到_标志没了又略过() async throws {
        make("build/DerivedData/深/a.txt", "build/b.txt")
        bench.add(work + "/build")
        #expect(try await bench.matches())
        #expect(try !has("build/DerivedData/深/a.txt"))
        for hasOuter in [false, true] {
            if hasOuter { bench.add(work); #expect(try await bench.matches()) }
            make("build/CMakeCache.txt")
            #expect(try await bench.matches())
            #expect(try has("build/DerivedData/深/a.txt") && skipped().isEmpty)
            remove("build/CMakeCache.txt")
            #expect(try await bench.matches())
            #expect(try !has("build/DerivedData/深/a.txt") && skipped() == ["build/DerivedData"])
        }
        // 旁边的标志由外层的监听带到。
        make("setup.py")
        #expect(try await bench.matches())
        #expect(try has("build/DerivedData/深/a.txt"))
        off([.python])
        #expect(try await bench.matches())
        #expect(try !has("build/DerivedData/深/a.txt"))
        // 只剩里面那个，它旁边的听不到，下次对账补上。
        off([]); bench.remove(bench.settings.roots[1].id)
        #expect(try await bench.matches())
        remove("setup.py")
        await bench.restart()
        #expect(try await bench.matches())
        #expect(try !has("build/DerivedData/深/a.txt"))
    }
    @Test func 单独添加默认不查找的三个_里面也不套内置规则() async throws {
        make("node_modules/包/package.json", "node_modules/包/dist/深/a.js", ".build/DerivedData/a.o")
        bench.add(work); bench.add(work + "/node_modules"); bench.add(work + "/.build")
        #expect(try await bench.matches())
        #expect(try has("node_modules/包/dist/深/a.js") && has(".build/DerivedData/a.o") && skipped().isEmpty)
    }

    // MARK: 问索引

    @Test func 略过了多少_名称命中了哪些_某处是不是被略过_认成目录记录() async throws {
        make("甲/package.json", "甲/build/index.html", "甲/dist/包.dmg", "甲/dist/里/a.js", "乙/setup.py", "乙/build/a.o", "丙/build/报告.pdf", "工具.app/Contents/a", "node_modules/a.js")
        bench.settings.excludes.removeAll { $0 == .packages }
        let id = bench.add(work)
        #expect(try await bench.matches())
        #expect(await bench.until { bench.index.skipped == [.web: 2, .python: 1] })
        let hits = try await bench.index.querySkipped(.parse("build"), limit: 9)
        #expect(Set(hits.map(\.path)) == [work + "/甲/build", work + "/乙/build"] && hits.allSatisfy { $0.kind == .folder && $0.root == id && $0.size == nil && bench.index.isCurrent($0) })
        #expect(try await bench.index.querySkipped(.parse("乙/build"), limit: 9).map(\.path) == [work + "/乙/build"])
        #expect(try await bench.index.querySkipped(.parse("工具"), limit: 9).isEmpty)   // 应用也是「自己不列」，但不是缓存
        #expect(try await bench.paths("build") == [work + "/丙/build"])
        let asked = ["甲/build", "甲/build/index.html", "甲/dist", "甲/dist/包.dmg", "甲/dist/里", "甲/dist/里/a.js", "丙/build", "丙/build/报告.pdf", "没有", "node_modules/a.js"].map { work + "/" + $0 } + ["/别处/build", work]
        #expect(try await bench.index.skips(asked) == [work + "/甲/build": "web-build", work + "/甲/build/index.html": "web-build", work + "/甲/dist": "web-dist", work + "/甲/dist/里": "web-dist", work + "/甲/dist/里/a.js": "web-dist"])
        #expect(await bench.index.locate(URL(filePath: work))?.id == id)
        let found = try #require(await bench.index.locate(URL(filePath: work + "/乙/build")))
        #expect(found.title == "build" && found.path == work + "/乙/build" && found.volume == "主盘" && found.relative == "资料/工作/乙/build")
        // 添加了它，就不再算略过。
        bench.settings.roots.append(found); bench.index.apply(bench.settings)
        #expect(try await bench.matches())
        #expect(try await bench.index.skips([found.path, found.path + "/a.o"]).isEmpty)
        #expect(try await bench.index.querySkipped(.parse("build"), limit: 9).map(\.path) == [work + "/甲/build"])
    }

    // MARK: 升级

    /// 旧版的库没有那张表、也没记规则：行编号不变，只重看受影响的，期间照样查得到。
    @Test func 旧版的索引库升级_行编号不变_只重看受影响的_期间查得到() async throws {
        OldIndex.build(in: world)
        bench.settings.roots = OldIndex.roots
        try OldIndex.data().write(to: bench.folder.appending(path: Schema.file))
        let old = Dictionary(uniqueKeysWithValues: try #require(try IndexReader.open(in: bench.folder)).all("select id, name from entry") { ($0.int(0), $0.text(1)) })
        #expect(old.count > 25)
        // 读的一方碰到旧库，当成一个都没略过。
        let views = bench.settings.roots.map { RootView(id: $0.id, title: $0.title, path: $0.path, display: .current, isPaused: false, isLocal: true) }, reader = IndexReader(folder: bench.folder, disk: world)
        #expect(try await reader.skips([work + "/前端/dist"], in: views).isEmpty)
        #expect(try await reader.find(.parse("dist"), limit: 9, isSkipped: true, in: views, by: StopFlag()).hits.isEmpty)
        world.forget()
        bench.index.apply(bench.settings)
        for _ in 0..<20 {
            #expect(try await bench.paths("甲.txt").count == 1)
            #expect(try await bench.paths("图.png").map { $0 } == [OldIndex.inner + "/图.png"])
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(try await bench.matches())
        #expect(try skipped() == ["前端/dist", "引擎/target", "缓存", "编译/build"] && has("前端/dist/安装包.dmg") && has("build/报告.pdf"))
        #expect(!world.listed.contains(work + "/合同") && !world.listed.contains(work + "/前端/src"))   // 不整库重扫
        let new = try #require(try IndexReader.open(in: bench.folder)).all("select id, name from entry where tree > 0") { ($0.int(0), $0.text(1)) }
        for (id, name) in new { #expect(old[id] == name) }
        #expect(await bench.until { bench.status(OldIndex.roots[1].id).count == 3 })
        // 再开一次什么都不用重看。
        await bench.restart { world.forget() }
        #expect(try await bench.matches())
        #expect(world.listed.isEmpty)
    }
    /// 外层略过的那一批提交时，里面单独添加的从共用外层的行变成自己一棵树。查询要问库好几句，前后两种样子不能各看一半。
    @Test func 查到一半_里面单独添加的正好分出去_照样查得到() async throws {
        OldIndex.build(in: world)
        try OldIndex.data().write(to: bench.folder.appending(path: Schema.file))
        let folder = bench.folder, isDone = StopFlag(), reader = IndexReader(folder: folder, disk: world)
        let views = OldIndex.roots.map { RootView(id: $0.id, title: $0.title, path: $0.path, display: .current, isPaused: false, isLocal: true) }
        // 两句之间的空档很短，撞一次多半撞不上：来回分出去、并回来，一边不停地查。
        let writer = Task.detached {
            defer { isDone.raise() }
            let database = try Schema.open(in: folder), outer = OldIndex.roots[0].id.uuidString, inner = OldIndex.roots[1].id.uuidString
            func root(_ key: String) throws -> Int64 { try #require(try database.first("select id from root where key = ?", .text(key)) { $0.int(0) }) }
            let (shared, own) = (try root(outer), try root(inner))
            let (entry, parent) = try #require(try database.first("select id, parent from entry where name = '成品' and kind = 1") { ($0.int(0), $0.int(1)) })
            for round in 0..<4000 {
                let isApart = round % 2 == 0
                try database.transaction {
                    try database.run("update entry set parent = ?, tree = ? where id = ?", .int(isApart ? 0 : parent), .int(isApart ? own : shared), .int(entry))
                    try database.run("update root set entry = ? where id = ?", .int(isApart ? entry : 0), .int(own))
                }
            }
        }
        var asked = 0, missed = 0
        while !isDone.isRaised {
            asked += 1
            if try await reader.find(.parse("图.png"), limit: 9, in: views, by: StopFlag()).hits.map(\.path) != [OldIndex.inner + "/图.png"] { missed += 1 }
        }
        try await writer.value
        #expect(missed == 0, "查了 \(asked) 次")
    }
    @Test func 升级时用户自己挡着标志文件_照样认得() async throws {
        make("缓存/a.o", "缓存/里/b.o")
        world.make(work + "/缓存/CACHEDIR.TAG").text = Self.tag
        bench.settings.excludes.append(.suffix("tag"))
        off([.other]); bench.add(work)
        #expect(try await bench.matches())
        off([])
        #expect(try await bench.matches())
        #expect(try skipped() == ["缓存"])
    }
    /// 换回旧版用过一阵：它不认识那张表，行编号却重用了。
    @Test func 留下的记号对不上行_清掉并重判() async throws {
        make("Cargo.toml", "target/a.o", "文稿/b.txt")
        bench.add(work)
        #expect(try await bench.matches())
        await bench.restart {
            let database = try! Database(bench.folder.appending(path: Schema.file)), ids = [try! id("文稿")!, try! id("target")!]
            try! database.run("update entry set kind = 1 where id = ?", .int(ids[1]))
            try! database.run("insert into skipped values(?, 'rust-target')", .int(ids[0]))
        }
        #expect(try await bench.matches())
        #expect(try skipped() == ["target"])
    }
    private func id(_ name: String) throws -> Int64? { try IndexReader.open(in: bench.folder)?.first("select id from entry where name = ? and tree > 0", .text(name)) { $0.int(0) } }
}
