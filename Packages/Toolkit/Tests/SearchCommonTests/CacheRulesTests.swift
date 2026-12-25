import Foundation
import SearchCommon
import Testing

/// 照一串文件路径答标志的替身。结尾带斜杠的是空文件夹，`contents` 里的是有内容的文件。
private struct FakeTree {
    var files: Set<String>, contents: [String: String] = [:]
    private var known: Set<String> = []
    init(_ files: [String], contents: [String: String] = [:]) {
        self.files = Set(files).union(contents.keys); self.contents = contents
        for file in self.files {
            let parts = file.split(separator: "/")
            for count in parts.indices { known.insert("/" + parts[...count].joined(separator: "/")) }
        }
    }
    func has(_ path: String) -> Bool { known.contains(path) }
    func names(_ folder: String) -> [String] { Set(known.filter { $0.hasPrefix(folder + "/") }.map { String($0.dropFirst(folder.count + 1).split(separator: "/")[0]) }).sorted() }
    func signs(_ path: String) -> CacheSigns {
        let parent = (path as NSString).deletingLastPathComponent
        return CacheSigns(beside: { has("\(parent)/\($0)") }, inside: { has("\(path)/\($0)") }, names: { names(path) }, head: { Data((contents["\(path)/\($0)"] ?? "").utf8.prefix($1)) })
    }
}
private let home = "/Users/me", work = "/Users/me/代码/甲"
private let tag = "Signature: 8a477f597d28d172789f06886806bc55\n# 说明"

private func hit(_ path: String, _ files: [String] = [], contents: [String: String] = [:], off: Set<CacheRule.Group> = [], in scope: CacheScope = CacheScope(), moment: CacheMoment = .whole) -> String? {
    CacheFilter(off: off, home: home).rule(at: path, in: scope, moment: moment, signs: FakeTree(files, contents: contents).signs(path))?.id
}

@Suite struct 内置规则表 {
    /// 一例：哪个文件夹，磁盘上另有什么。都写成相对 `work`，`~/` 开头的相对个人目录。
    struct Sample { var path: String, files: [String], contents: [String: String]
        init(_ path: String, _ files: String..., contents: [String: String] = [:]) {
            self.path = Self.full(path); self.files = files.map(Self.full); self.contents = Dictionary(uniqueKeysWithValues: contents.map { (Self.full($0), $1) })
        }
        static func full(_ path: String) -> String { path.hasPrefix("~/") ? home + path.dropFirst() : "\(work)/\(path)" }
        var hit: String? { SearchCommonTests.hit(path, files, contents: contents) }
    }
    /// 照规则表手写，不从代码里的表推出来。
    static let samples: [String: (yes: [Sample], no: [Sample])] = [
        "bower": ([.init("bower_components"), .init("JSPM_Packages")], [.init("components")]),
        "web-framework": ([.init(".next"), .init(".svelte-kit")], [.init("next"), .init(".next2")]),
        "web-tools": ([.init(".turbo"), .init(".pnpm-store")], [.init("vite")]),
        "web-output": ([.init(".output", "package.json"), .init(".cache", "package.json")], [.init(".output"), .init("storybook-static", "storybook-static/package.json"), .init("~/桌面/.temp", "~/package.json")]),
        "web-nested": ([.init(".nx/cache"), .init(".Yarn/Unplugged"), .init(".vuepress/dist")], [.init("cache"), .init(".yarn/releases"), .init(".nx/a/cache")]),
        "web-dist": ([.init("dist", "package.json")], [.init("dist"), .init("dist", "dist/package.json")]),
        "web-build": ([.init("build", "package.json", "build/index.html"), .init("build", "package.json", "build/asset-manifest.json")], [.init("build", "package.json"), .init("build", "build/index.html"), .init("build", "package.json", "build/a/index.html")]),
        "web-export": ([.init("out", "out/_next/a.js")], [.init("out", "out/a.js"), .init("out", "_next/a.js")]),
        "web-coverage": ([.init("coverage", "coverage/lcov.info"), .init("coverage", "coverage/lcov-report/index.html")], [.init("coverage", "coverage/保单.pdf")]),
        "web-home": ([.init("~/.npm/_cacache"), .init("~/Library/pnpm/store"), .init("~/.nvm/versions")], [.init("~/.npm"), .init("a/.npm/_cacache"), .init("~/.nvm/versions/node")]),
        "py-cache": ([.init("__pycache__"), .init("htmlcov")], [.init("pycache")]),
        "py-tools": ([.init("site-packages"), .init("甲.egg-info")], [.init("甲.egg-info2"), .init("eggs")]),
        "py-venv": ([.init("venv", "venv/pyvenv.cfg"), .init(".env", ".env/pyvenv.cfg")], [.init("env"), .init("我的项目", "我的项目/pyvenv.cfg"), .init("venv", "pyvenv.cfg")]),
        "py-conda": ([.init("随便", "随便/conda-meta/history")], [.init("随便", "随便/conda-meta/a"), .init("随便", "随便/conda-meta/history", "随便/environment.yml"), .init("随便", "随便/conda-meta/history", "随便/package.json")]),
        "py-dist": ([.init("dist", "setup.py"), .init("dist", "pyproject.toml")], [.init("dist", "main.py")]),
        "py-build": ([.init("build", "setup.py")], [.init("build", "pyproject.toml")]),
        "py-home": ([.init("~/.pyenv/versions"), .init("~/miniforge3/pkgs")], [.init("~/.pyenv"), .init("pkgs")]),
        "rust-target": ([.init("target", "Cargo.toml"), .init("target", "target/.rustc_info.json")], [.init("target"), .init("target", "target/Cargo.toml"), .init("target2", "Cargo.toml")]),
        "rust-home": ([.init("~/.cargo/registry"), .init("~/.rustup/toolchains")], [.init("~/.cargo/bin")]),
        "go-vendor": ([.init("vendor", "vendor/modules.txt", "go.mod"), .init("vendor", "vendor/modules.txt", "go.work")], [.init("vendor", "vendor/modules.txt"), .init("vendor", "go.mod")]),
        "go-home": ([.init("~/go/pkg/mod")], [.init("~/go/src"), .init("go/pkg/mod")]),
        "gradle-project": ([.init(".gradle"), .init(".cxx")], [.init("~/.gradle"), .init("gradle")]),
        "gradle-build": ([.init("build", "build.gradle.kts"), .init("build", "settings.gradle")], [.init("build"), .init("build", "gradle.properties")]),
        "jvm-target": ([.init("target", "pom.xml"), .init("target", "deps.edn")], [.init("target", "readme.md")]),
        "jvm-tools": ([.init(".metals")], [.init("metals")]),
        "idea-out": ([.init("out", "out/production/a", ".idea/a")], [.init("out", "out/production/a"), .init("out", ".idea/a")]),
        "jvm-home": ([.init("~/.gradle/caches"), .init("~/.m2/repository"), .init("~/Library/Android/sdk")], [.init("~/.gradle/init.d"), .init("Library/Android/sdk")]),
        "xcode-derived": ([.init("DerivedData"), .init("xcuserdata")], [.init("Archives")]),
        "xcode-build": ([.init("旧的", "旧的/ModuleCache.noindex/a"), .init("旧的", "旧的/CompilationCache.noindex/a")],
                        [.init("旧的", "ModuleCache.noindex/a"), .init("旧的", "旧的/ModuleCache.noindex/a", "旧的/App.xcodeproj/a"), .init("旧的", "旧的/CompilationCache.noindex/a", "旧的/App.XCWorkspace/a"), .init("旧的", "旧的/ModuleCache.noindex/a", "旧的/Package.swift")]),
        "pods": ([.init("Pods", "Podfile"), .init("Pods", "Pods/Manifest.lock")], [.init("Pods"), .init("Pods", "Podfile.lock")]),
        "carthage": ([.init("Carthage/Build")], [.init("Carthage/Checkouts"), .init("Build")]),
        "apple-home": ([.init("~/Library/Developer/Xcode/iOS DeviceSupport"), .init("~/Library/Developer/CoreSimulator/Devices")], [.init("~/Library/Developer/Xcode/Archives"), .init("~/Library/Developer/Xcode/a/iOS DeviceSupport"), .init("iOS DeviceSupport")]),
        "cmake-named": ([.init("CMakeFiles"), .init("cmake-build-debug"), .init(".cache/clangd")], [.init("cmake"), .init("clangd")]),
        "cmake-build": ([.init("build", "build/CMakeCache.txt"), .init("build-arm", "build-arm/CMakeCache.txt"), .init("out", "out/CMakeCache.txt")], [.init("甲", "甲/CMakeCache.txt"), .init("build", "build/CMakeCache.txt", "build/CMakeLists.txt"), .init("build", "CMakeCache.txt")]),
        "dart-tool": ([.init(".dart_tool")], [.init("dart_tool")]),
        "flutter-build": ([.init("build", "pubspec.yaml")], [.init("build", "pubspec.lock")]),
        "dart-home": ([.init("~/.pub-cache/hosted"), .init("~/fvm/versions")], [.init("~/.pub-cache/bin")]),
        "unity": ([.init("Library", "Assets/a", "ProjectSettings/ProjectVersion.txt"), .init("Obj", "Assets/a", "ProjectSettings/ProjectVersion.txt")],
                  [.init("library", "Assets/a", "ProjectSettings/ProjectVersion.txt"), .init("Library", "Assets/a"), .init("Logs", "ProjectSettings/ProjectVersion.txt"), .init("Builds", "Assets/a", "ProjectSettings/ProjectVersion.txt")]),
        "game-named": ([.init("DerivedDataCache"), .init(".godot")], [.init("Saved")]),
        "vcs": ([.init(".hg"), .init(".svn")], [.init("svn")]),
        "infra": ([.init(".terraform"), .init("cdk.out")], [.init("terraform")]),
        "dotnet": ([.init(".vs"), .init("obj", "obj/project.assets.json")], [.init("obj"), .init("bin", "bin/project.assets.json")]),
        "php-vendor": ([.init("vendor", "vendor/autoload.php", "composer.json")], [.init("vendor", "vendor/autoload.php"), .init("vendor", "composer.json")]),
        "ruby-bundle": ([.init("vendor/bundle")], [.init("bundle"), .init("vendor")]),
        "functional": ([.init(".stack-work"), .init("_opam")], [.init("opam")]),
        "beam-build": ([.init("_build", "mix.exs"), .init("deps", "mix.exs")], [.init("deps")]),
        "dune-build": ([.init("_build", "dune-project")], [.init("_build")]),
        "r-library": ([.init("renv/library")], [.init("library")]),
        "tagged": ([.init("随便", contents: ["随便/CACHEDIR.TAG": tag])], [.init("随便", contents: ["随便/CACHEDIR.TAG": "Signature: 8a47"]), .init("随便", contents: ["随便/CACHEDIR.TAG": " " + tag]), .init("随便", "随便/CACHEDIR.TAG/a"), .init("随便", contents: ["CACHEDIR.TAG": tag])]),
        "other-home": ([.init("~/.cache"), .init("~/library/caches"), .init("~/Library/Containers/com.a.b/Data/Library/Caches"), .init("~/OrbStack")], [.init("~/Library/Containers/com.a.b/Data/Documents"), .init("~/Library/Containers/a/b/Data/Library/Caches"), .init("OrbStack"), .init("~/Library")]),
    ]

    @Test(arguments: CacheRule.all.map(\.id)) func 每一行都有正反两例(_ id: String) throws {
        let (yes, no) = try #require(Self.samples[id], "没有例子")
        #expect(!yes.isEmpty && !no.isEmpty)
        for sample in yes { #expect(sample.hit == id, "\(sample)") }
        for sample in no { #expect(sample.hit == nil, "\(sample)") }
    }
    /// 每个写法配每个标志各试一遍，再逐个抽掉标志里的一项。
    @Test(arguments: CacheRule.all.map(\.id)) func 每个写法配每个标志都认得_少一项就不认(_ id: String) throws {
        let rule = try #require(CacheRule.named(id))
        func only(_ path: String, _ files: [String], _ contents: [String: String]) -> Bool { CacheFilter(home: home).holds(id, at: path, signs: FakeTree(files, contents: contents).signs(path)) }
        for item in rule.cases {
            for match in item.matches {
                let path = switch match {
                case .any: "\(work)/随便"
                case .name(let name): "\(work)/\(name)"
                case .prefix(let text): "\(work)/\(text)x"
                case .suffix(let text): "\(work)/x\(text)"
                case .nested(let parent, let name): "\(work)/\(parent)/\(name)"
                case .home(let place): "\(home)/\(place.replacing("*", with: "x "))"
                }
                #expect(only(path, [], [:]) == item.signs.isEmpty, "\(path)")
                #expect(!only(path + "-", item.signs.flatMap { $0.beside.map { "\(work)/\($0)" } }, [:]) || { if case .prefix = match { true } else { false } }(), "\(path)")
                for sign in item.signs {
                    let files = sign.beside.map { "\(work)/\($0)" } + sign.inside.map { "\(path)/\($0)" }, contents = sign.tag.map { ["\(path)/\($0.file)": $0.prefix] } ?? [:]
                    #expect(only(path, files, contents), "\(path) \(sign)")
                    for index in files.indices { var less = files; less.remove(at: index); #expect(!only(path, less, contents), "\(path) 少了 \(files[index])") }
                    for absent in sign.insideAbsent { #expect(!only(path, files + ["\(path)/\(absent.replacing("*", with: "x"))"], contents), "\(path) 多了 \(absent)") }
                }
            }
        }
    }
    /// 规则表是唯一的依据：编号、分组、认什么、标志逐行对照，表里改了而这里没改，或反过来，都不通过。
    @Test func 与规则表文件逐行一致() throws {
        let file = (0..<5).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }.appending(path: "specs/search-navigation/rules.md")
        func quoted(_ text: some StringProtocol) -> [String] { text.split(separator: "`", omittingEmptySubsequences: false).enumerated().filter { $0.offset % 2 == 1 }.map { String($0.element) } }
        var group = "", title = "", ids: [String] = []
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
            if line.hasPrefix("## ") { group = quoted(line).first ?? ""; title = line.dropFirst(3).split(separator: "`")[0].trimmingCharacters(in: .whitespaces); continue }
            let cells = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard !group.isEmpty, cells.count == 5, let id = quoted(cells[1]).first else { continue }
            ids.append(id)
            let rule = try #require(CacheRule.named(id), "\(id)")
            #expect(rule.group.rawValue == group && rule.group.title == title, "\(id)")
            let spelled = rule.cases.flatMap { $0.matches + $0.except }.compactMap { match -> String? in
                switch match {
                case .any: nil
                case .name(let text), .prefix(let text), .suffix(let text): text
                case .nested(let parent, let name): "\(parent)/\(name)"
                case .home(let path): "~/\(path)"
                }
            }
            #expect(Set(spelled) == Set(quoted(cells[2])) && cells[2].contains("任意名称") == rule.cases.contains { $0.matches.contains(.any) }, "\(id)")
            let signs = rule.cases.flatMap(\.signs).flatMap { sign in sign.beside + sign.inside + sign.insideAbsent + (sign.tag.map { [$0.file, $0.prefix] } ?? []) }
            #expect(Set(signs) == Set(quoted(cells[3])).subtracting(id == "dotnet" ? ["obj"] : []), "\(id)")
            #expect(cells[2].contains("第一层的文件照收") == rule.keepsTopFiles && cells[2].contains("分大小写") == rule.cases.contains(where: \.isCaseSensitive), "\(id)")
        }
        #expect(ids == CacheRule.all.map(\.id) && Set(ids).count == ids.count)
    }
    @Test func 摘要每次一样_有增减就变() throws {
        #expect(CacheRule.named("rust-target")?.digest == "92ebb1b3fdf2080f")
        #expect(Set(CacheRule.all.map(\.digest)).count == CacheRule.all.count)
        let sign = try #require(CacheRule.named("dune-build")?.cases[0].signs[0])
        for rule in CacheRule.all {
            func changed(_ edit: (inout CacheRule) -> Void) -> Bool { var new = rule; edit(&new); return new.digest != rule.digest }
            #expect(changed { $0.keepsTopFiles.toggle() } && changed { $0.cases[0].matches.append(.name("新的")) } && changed { $0.cases[0].matches.removeLast() } && changed { $0.cases[0].except.append(.name("新的")) })
            #expect(changed { $0.cases[0].isCaseSensitive.toggle() } && changed { $0.cases[0].signs.append(sign) } && changed { $0.cases.append($0.cases[0]) })
            for (i, item) in rule.cases.enumerated() { for j in item.signs.indices { #expect(changed { $0.cases[i].signs.remove(at: j) } && changed { $0.cases[i].signs[j].insideAbsent.append("新的") } && changed { $0.cases[i].signs[j].inside.append("新的") }) } }
        }
    }
}

@Suite struct 内置规则的判断 {
    /// 表里出现过的全部标志，放进 `folder`。
    private func everySign(in folder: String) -> ([String], [String: String]) {
        let signs = CacheRule.all.flatMap(\.cases).flatMap(\.signs)
        return (signs.flatMap { $0.beside + $0.inside }.map { "\(folder)/\($0)" }, Dictionary(signs.compactMap(\.tag).map { ("\(folder)/\($0.file)", $0.prefix) }) { first, _ in first })
    }
    @Test func 受保护的文件夹里放任何标志_自己不略过() {
        for path in ["", "/Desktop", "/Documents", "/Downloads", "/Pictures", "/Music", "/Movies", "/desktop", "/Library/Mobile Documents", "/Library/Mobile Documents/com~apple~CloudDocs", "/Library/CloudStorage", "/Library/CloudStorage/某盘", "/Library"].map({ home + $0 }) + ["/Users"] {
            let (files, contents) = everySign(in: path)
            #expect(hit(path, files, contents: contents) == nil, "\(path)")
            for (file, text) in contents { #expect(hit(path, contents: [file: text]) == nil) }
            for file in files { #expect(hit(path, [file]) == nil, "\(path) \(file)") }
        }
        // 只保护这几处自己，再深一层照样判断。
        #expect(hit("\(home)/Pictures/a", contents: ["\(home)/Pictures/a/CACHEDIR.TAG": tag]) == "tagged" && hit("\(home)/Library/CloudStorage/某盘/a/target", ["\(home)/Library/CloudStorage/某盘/a/Cargo.toml"]) == "rust-target")
    }
    @Test func 直接放在桌面这几处的标志_不让旁边的文件夹被略过() {
        for folder in [home, "\(home)/Desktop", "\(home)/Documents", "\(home)/Downloads"] {
            for file in everySign(in: folder).0 {
                for name in ["dist", "build", "target", "vendor", "out", "deps", "Library", "Pods"] where !file.hasPrefix("\(folder)/\(name)/") { #expect(hit("\(folder)/\(name)", [file]) == nil, "\(folder)/\(name) \(file)") }
            }
            // 里面的标志照算。
            #expect(hit("\(folder)/target", ["\(folder)/target/.rustc_info.json"]) == "rust-target" && hit("\(folder)/build", ["\(folder)/build/CMakeCache.txt"]) == "cmake-build")
        }
        #expect(hit("\(home)/Pictures/dist", ["\(home)/Pictures/package.json"]) == "web-dist")
    }
    @Test func 里面有git的不略过_文件与文件夹都算() {
        for path in ["\(work)/target", "\(work)/DerivedData", "\(home)/.cargo/registry", "\(work)/dist"] {
            let signs = ["\(work)/Cargo.toml", "\(work)/package.json"]
            #expect(hit(path, signs) != nil && hit(path, signs + ["\(path)/.git"]) == nil && hit(path, signs + ["\(path)/.git/HEAD"]) == nil)
            #expect(hit(path, signs + ["\(path)/a/.git"]) != nil)
        }
    }
    @Test func 答不知道的一律不略过() {
        let known = FakeTree(["\(work)/package.json", "\(work)/build/index.html"], contents: ["\(work)/随便/CACHEDIR.TAG": tag])
        func rule(_ path: String, _ edit: (inout CacheSigns) -> Void = { _ in }) -> String? { var signs = known.signs(path); edit(&signs); return CacheFilter(home: home).rule(at: path, signs: signs)?.id }
        #expect(rule("\(work)/build") == "web-build" && rule("\(work)/随便") == "tagged" && rule("\(work)/__pycache__") == "py-cache")
        #expect(rule("\(work)/build") { $0.beside = { _ in nil } } == nil && rule("\(work)/build") { $0.inside = { _ in nil } } == nil && rule("\(work)/随便") { $0.head = { _, _ in nil } } == nil)
        // 名称独特的也要先看里面有没有 .git，看不到就不略过。
        #expect(rule("\(work)/__pycache__") { $0.inside = { _ in nil } } == nil)
        let xcode = FakeTree(["\(work)/旧的/ModuleCache.noindex/a"]).signs("\(work)/旧的")
        var blind = xcode
        blind.names = { nil }
        #expect(CacheFilter(home: home).rule(at: "\(work)/旧的", signs: xcode)?.id == "xcode-build" && CacheFilter(home: home).rule(at: "\(work)/旧的", signs: blind) == nil)
        // 前面有一条答不上来，后面的成立也不略过；已经命中的不再往下问。
        #expect(rule("\(work)/dist") { $0.inside = { $0 == ".git" ? false : nil } } == "web-dist" && hit("\(work)/build", ["\(work)/setup.py"]) == "py-build")
        #expect(CacheFilter(home: home).rule(at: "\(work)/build", signs: CacheSigns(beside: { $0 == "setup.py" ? true : nil }, inside: { _ in false }, names: { [] }, head: { _, _ in Data() })) == nil)
    }
    @Test func 名称对上了才问_清单命中后才列() {
        var asked: [String] = []
        func ask(_ path: String, _ tree: FakeTree, moment: CacheMoment = .whole) -> [String] {
            asked = []
            let real = tree.signs(path)
            _ = CacheFilter(home: home).rule(at: path, moment: moment, signs: CacheSigns(beside: { asked.append("旁边 \($0)"); return real.beside($0) }, inside: { asked.append("里面 \($0)"); return real.inside($0) },
                                                                                          names: { asked.append("清单"); return real.names() }, head: { asked.append("开头 \($0) \($1)"); return real.head($0, $1) }))
            return asked
        }
        let bare = ["里面 conda-meta/history", "里面 ModuleCache.noindex", "里面 CompilationCache.noindex", "里面 CACHEDIR.TAG"]
        #expect(ask("\(work)/报价", FakeTree([])) == bare && ask("\(work)/报价", FakeTree([]), moment: .fromAbove).isEmpty)
        #expect(ask("\(work)/DerivedData", FakeTree([])).last == "里面 .git" && ask("\(work)/DerivedData", FakeTree([]), moment: .fromAbove) == ["里面 .git"])
        // 两个带 * 的写法、两种标志都在，清单也只列一次。
        let caches = ["\(work)/a/ModuleCache.noindex/b", "\(work)/a/CompilationCache.noindex/b"]
        for files in [[caches[0]], caches, caches + ["\(work)/a/A.xcworkspace/b"]] { #expect(ask("\(work)/a", FakeTree(files)).filter { $0 == "清单" }.count == 1) }
        #expect(hit("\(work)/a", caches) == "xcode-build" && hit("\(work)/a", caches + ["\(work)/a/A.xcworkspace/b"]) == nil)
        #expect(ask("\(work)/a", FakeTree([], contents: ["\(work)/a/CACHEDIR.TAG": tag])).contains("开头 CACHEDIR.TAG 43"))
    }
    @Test func 核对上一级时_要看里面的一条不答() {
        #expect(hit("\(work)/dist", ["\(work)/package.json"], moment: .fromAbove) == "web-dist" && hit("\(work)/build", ["\(work)/setup.py"], moment: .fromAbove) == "py-build" && hit("\(work)/.vs", moment: .fromAbove) == "dotnet")
        // 旁边已经有了也等它自己列完：这一条整个归里面那一步答。
        #expect(hit("\(work)/target", ["\(work)/Cargo.toml"], moment: .fromAbove) == nil && hit("\(work)/target", ["\(work)/Cargo.toml"]) == "rust-target")
        #expect(hit("\(work)/target", ["\(work)/pom.xml"], moment: .fromAbove) == "jvm-target" && hit("\(work)/a", contents: ["\(work)/a/CACHEDIR.TAG": tag], moment: .fromAbove) == nil)
        for rule in CacheRule.all { for item in rule.cases { #expect(item.looksInside == item.signs.contains { !$0.inside.isEmpty || $0.tag != nil }) } }
    }
    @Test func 只重问某一条() {
        let filter = CacheFilter(home: home), both = FakeTree(["\(work)/setup.py", "\(work)/pubspec.yaml", "\(work)/build/CMakeCache.txt"]).signs("\(work)/build")
        #expect(filter.rule(at: "\(work)/build", signs: both)?.id == "py-build")
        #expect(filter.holds("flutter-build", at: "\(work)/build", signs: both) && filter.holds("cmake-build", at: "\(work)/build", signs: both))
        #expect(!filter.holds("gradle-build", at: "\(work)/build", signs: both) && !filter.holds("没有这条", at: "\(work)/build", signs: both) && !filter.holds("rust-target", at: "\(work)/build", signs: both))
        #expect(!CacheFilter(off: [.cpp], home: home).holds("cmake-build", at: "\(work)/build", signs: both) && !filter.holds("py-build", at: "\(work)/build", in: CacheScope(base: "\(work)/build"), signs: both))
        #expect(!filter.holds("py-build", at: "\(work)/build", signs: FakeTree(["\(work)/setup.py", "\(work)/build/.git"]).signs("\(work)/build")))
    }
    @Test func 从哪个目录算起_和它自己是不是缓存() {
        let files = ["\(work)/Cargo.toml", "\(work)/target/a/__pycache__/b"], target = "\(work)/target", inner = "\(target)/a/__pycache__"
        #expect(hit(target, files) == "rust-target" && hit(target, files, in: CacheScope(base: work)) == "rust-target" && hit(target, files, in: CacheScope(base: target)) == nil)
        #expect(hit(inner, files, in: CacheScope(base: "\(target)/a")) == "py-cache" && hit(inner, files, in: CacheScope(base: target, isCache: true)) == nil)
    }
    @Test func 关掉一组只影响这一组() {
        let files = ["\(work)/package.json", "\(work)/setup.py"]
        #expect(hit("\(work)/dist", files) == "web-dist" && hit("\(work)/dist", files, off: [.web]) == "py-dist" && hit("\(work)/dist", files, off: [.web, .python]) == nil)
        for rule in CacheRule.all { for sample in 内置规则表.samples[rule.id]?.yes ?? [] { #expect(hit(sample.path, sample.files, contents: sample.contents, off: [rule.group]) != rule.id) } }
    }
    @Test func 名称对得上的有哪些() {
        let filter = CacheFilter(home: home)
        func ids(_ path: String) -> [String] { filter.candidates(at: path).map(\.rule.id) }
        #expect(ids("\(work)/vendor") == ["py-conda", "go-vendor", "xcode-build", "php-vendor", "tagged"] && ids("\(home)/Desktop").isEmpty && ids("/").isEmpty)
        #expect(filter.candidates(at: "\(work)/.vs").first { $0.rule.id == "dotnet" }?.cases.map(\.looksInside) == [false])
        #expect(filter.candidates(at: "\(work)/obj").first { $0.rule.id == "dotnet" }?.cases.map(\.looksInside) == [true])
    }
}

@Suite struct 不查找加上内置规则 {
    private func allows(_ path: String, _ files: [String], _ rules: [ExcludeRule] = ExcludeRule.defaults, under base: String = work, isCache: Bool = false, isFolder: Bool = false, off: Set<CacheRule.Group> = []) -> Bool {
        let tree = FakeTree(files)
        return ExcludeFilter(rules, off: off, home: home).allows("\(work)/\(path)", under: base, isCache: isCache, isFolder: isFolder, isHidden: { _ in false }, signs: { tree.signs($0) })
    }
    @Test func 逐段判断_不给标志就照旧() {
        let files = ["\(work)/Cargo.toml", "\(work)/target/debug/a"]
        #expect(!allows("target/debug/a", files) && !allows("target", files, isFolder: true) && allows("target/debug/a", []) && allows("target/debug/a", files, off: [.rust]))
        #expect(ExcludeFilter(ExcludeRule.defaults, home: home).allows("\(work)/DerivedData/a", under: work, isFolder: false) { _ in false })
        // 单独添加的目录本身是缓存：里面不套内置规则，用户自己的照样有效。
        #expect(allows("target/build/DerivedData/a", files, under: "\(work)/target", isCache: true) && !allows("target/build/DerivedData/a", files, under: "\(work)/target"))
        #expect(!allows("target/node_modules/a", files, under: "\(work)/target", isCache: true))
    }
    @Test func dist里第一层的文件照收_更深的不收() {
        let files = ["\(work)/package.json"]
        #expect(allows("dist/安装包.dmg", files) && !allows("dist/assets/a.js", files) && !allows("dist/assets", files, isFolder: true) && !allows("dist", files, isFolder: true))
        // 看起来是一个文件的文件夹归文件；它里面不看。用户的后缀规则照样有效。
        #expect(allows("dist/图库.photoslibrary", files, isFolder: true) && !allows("dist/图库.photoslibrary/a", files, []) && !allows("dist/甲.app", files, isFolder: true) && !allows("dist/a.map", files, [.suffix("map")]))
        #expect(allows("dist/assets/a.js", [], isFolder: false) && allows("dist/assets/a.js", files, off: [.web]))
    }
    @Test func 结论写明命中哪一条() {
        let filter = ExcludeFilter(ExcludeRule.defaults, home: home), tree = FakeTree(["\(work)/package.json"])
        func verdict(_ name: String, in scope: CacheScope = CacheScope(base: work)) -> ExcludeFilter.Verdict { filter.verdict(name, at: "\(work)/\(name)", isFolder: true, isHidden: false, in: scope, signs: tree.signs("\(work)/\(name)")) }
        let dist = verdict("dist"), cache = verdict("__pycache__"), hidden = verdict(".next"), plain = verdict("src"), own = verdict("dist", in: CacheScope(base: "\(work)/dist"))
        #expect(dist.cache == "web-dist" && dist.isEntered && !dist.isListed && cache.cache == "py-cache" && !cache.isEntered && !cache.isListed)
        // 用户的「不查找」在前，那时不算内置规则命中。
        #expect(hidden.cache == nil && !hidden.isEntered && plain.cache == nil && plain.isListed && plain.isEntered && own.cache == nil && own.isListed && own.isEntered)
    }
}

@Suite struct 关掉的规则组 {
    /// 上一版真正存下的样子：没有后加的字段。
    private let old = Data(#"{"searchesContent":true,"excludes":[{"hidden":{}},{"name":{"_0":"node_modules"}},{"packages":{}},{"path":{"_0":"/旧的"}}],"roots":[{"id":"6F1B3C52-0D8E-4B6A-9B7C-1E2D3F4A5B6C","title":"工作","path":"/w/工作","volume":"V","relative":"w/工作","isPaused":true}]}"#.utf8)

    @Test func 旧版存下的照样读得出_目录清单还在() throws {
        let settings = try JSONDecoder().decode(FilesSettings.self, from: old)
        #expect(settings.roots.map(\.path) == ["/w/工作"] && settings.roots[0].isPaused && settings.searchesContent && settings.excludes == [.hidden, .name("node_modules"), .packages, .path("/旧的")] && settings.offCacheGroups.isEmpty)
    }
    @Test func 存了再读一样_不认识的组留着() throws {
        var settings = try JSONDecoder().decode(FilesSettings.self, from: old)
        settings.offCacheGroups = [.web, .rust]
        #expect(try JSONDecoder().decode(FilesSettings.self, from: JSONEncoder().encode(settings)) == settings && settings.offCacheGroups == [.web, .rust])
        let newer = Data(String(decoding: try JSONEncoder().encode(settings), as: UTF8.self).replacing(#""rust""#, with: #""以后的""#).utf8)
        var read = try JSONDecoder().decode(FilesSettings.self, from: newer)
        #expect(read.offCacheGroups == [.web] && read.roots == settings.roots)
        read.offCacheGroups = []
        #expect(try read.offCacheGroups.isEmpty && String(decoding: JSONEncoder().encode(read), as: UTF8.self).contains("以后的"))
        settings.offCacheGroups = []
        #expect(try settings == JSONDecoder().decode(FilesSettings.self, from: old))
    }
}
