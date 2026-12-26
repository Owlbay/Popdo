import CryptoKit
import Foundation
import Words

/// 内置过滤规则表的一行，照抄 `specs/search-navigation/rules.md`，要增减先改表。编号发布后不改。
public struct CacheRule: Sendable, Identifiable {
    /// 用户能整组关掉。编号存进偏好，发布后不改。
    public enum Group: String, Sendable, CaseIterable {
        case web, python, rust, go, jvm, apple, cpp, dart, game, other
        public var title: String {
            switch self {
            case .web: tr("网页前端")
            case .python: "Python"
            case .rust: "Rust"
            case .go: "Go"
            case .jvm: tr("Java 与安卓")
            case .apple: tr("苹果平台")
            case .cpp: tr("C 与 C++")
            case .dart: tr("Flutter 与 Dart")
            case .game: tr("游戏引擎")
            case .other: tr("其他工具")
            }
        }
    }
    public var id: String, group: Group
    /// 任一成立就算。
    public var cases: [Case]
    /// 里面第一层的文件照收，更深的不收。
    public var keepsTopFiles = false

    /// 内容摘要，存进索引库比对。每次启动都算出同一个；只由认什么、要什么标志决定，与编号、分组无关。
    public var digest: String {
        var parts = [keepsTopFiles ? "top" : ""]
        for item in cases {
            parts += ["case", item.isCaseSensitive ? "exact" : ""] + item.matches.map(\.spelling)
            parts += ["except"] + item.except.map(\.spelling)
            for sign in item.signs {
                parts += ["sign"] + sign.beside
                parts += ["inside"] + sign.inside
                parts += ["absent"] + sign.insideAbsent
                if let tag = sign.tag { parts += ["tag", tag.file, tag.prefix] }
            }
        }
        return SHA256.hash(data: Data(parts.joined(separator: "\n").utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
    public static func named(_ id: ID) -> CacheRule? { byID[id] }
    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
}
public struct Case: Sendable, Hashable {
    public enum Match: Sendable, Hashable {
        case any
        case name(String), prefix(String), suffix(String)
        /// 父名、子名，如 `.yarn` / `cache`。
        case nested(String, String)
        /// 相对个人目录，一段里可有一个 `*`。
        case home(String)
    }
    public var matches: [Match]
    public var isCaseSensitive = false
    public var except: [Match] = []
    /// 任一成立；空的表示只看名称。
    public var signs: [Sign] = []
    /// 要看「里面」的标志。核对上一级时答不了，等这个文件夹自己列完。
    public var looksInside: Bool { signs.contains { !$0.inside.isEmpty || !$0.insideAbsent.isEmpty || $0.tag != nil } }
}
/// 里面写的全部成立才算。都是确切的相对路径。
public struct Sign: Sendable, Hashable {
    public var beside: [String] = [], inside: [String] = []
    /// 命中后才看，可以写 `*.后缀`。
    public var insideAbsent: [String] = []
    public var tag: Tag?
    /// 普通文件，且开头是这几个字节。
    public struct Tag: Sendable, Hashable { public var file: String, prefix: String }
}

/// 一个文件夹旁边与里面的情况，由调用方回答。答 nil 是不知道，一律按不略过。问的都是确切的相对路径，可以有两段。
public struct CacheSigns {
    public var beside: (String) -> Bool?
    public var inside: (String) -> Bool?
    /// 里面一层的全部名称。只在命中以后、要排除的写法带 `*` 时才问，一次判断最多问一次。
    public var names: () -> [String]?
    /// 里面某个普通文件开头的几个字节。不是普通文件答空的。
    public var head: (_ file: String, _ count: Int) -> Data?
    public init(beside: @escaping (String) -> Bool?, inside: @escaping (String) -> Bool?, names: @escaping () -> [String]?, head: @escaping (String, Int) -> Data?) {
        self.beside = beside; self.inside = inside; self.names = names; self.head = head
    }
}
/// 判断时身在何处。
public struct CacheScope: Sendable, Equatable {
    /// 从哪个已添加的目录算起。它自己从不略过。
    public var base: String?
    /// 这个目录自己正是缓存文件夹：里面不套内置规则。
    public var isCache: Bool
    /// 上一级命中的规则。
    public var parent: CacheRule.ID?
    public init(base: String? = nil, isCache: Bool = false, parent: CacheRule.ID? = nil) { self.base = base; self.isCache = isCache; self.parent = parent }
}
public enum CacheMoment: Sendable {
    /// 核对上一级时：要看「里面」标志的一条不答。
    case fromAbove
    /// 文件夹自己列完了，或者能逐个去看：全部都答。
    case whole
}

/// 内置规则的判断，只看名称、位置与调用方的回答，自己不碰磁盘。
public struct CacheFilter: Sendable {
    /// 名称与位置对得上的一条，`cases` 只留对得上的。
    public struct Candidate: Sendable { public var rule: CacheRule, cases: [Case] }
    private struct Unknown: Error {}

    private let off: Set<CacheRule.Group>, home: String
    /// 不整个略过的，不分大小写。它们的上级也在内：上级略过了，它们就跟着消失。
    private let kept: Set<String>
    /// 它们的第一层也不整个略过。
    private let clouds: Set<String>
    /// 直接放在这几处的标志不算数。
    private let common: Set<String>
    public init(off: Set<CacheRule.Group> = [], home: String = URL.homeDirectory.path) {
        self.off = off; self.home = home.lowercased()
        func inHome(_ names: String...) -> Set<String> { Set(names.map { "\(home)/\($0)".lowercased() }) }
        clouds = inHome("Library/Mobile Documents", "Library/CloudStorage")
        common = inHome("Desktop", "Documents", "Downloads").union([self.home])
        var kept = common.union(clouds).union(inHome("Pictures", "Music", "Movies"))
        for var path in kept { while !path.isEmpty { kept.insert(path); path = Self.parent(of: path) } }
        self.kept = kept
    }

    /// 命中哪一条，照表的次序取第一条。只管内置规则，用户的「不查找」不在这里看。
    public func rule(at path: String, in scope: CacheScope = CacheScope(), moment: CacheMoment = .whole, signs: CacheSigns) -> CacheRule? {
        first(candidates(at: path), at: path, in: scope, moment, signs)
    }
    /// 只重问某一条还成不成立。编号已经不在表里、整组关了，都算不成立。
    public func holds(_ id: CacheRule.ID, at path: String, in scope: CacheScope = CacheScope(), signs: CacheSigns) -> Bool {
        first(candidates(at: path).filter { $0.rule.id == id }, at: path, in: scope, .whole, signs) != nil
    }
    /// 不问标志，只看名称与位置，有哪些可能命中。受保护的、看起来像一个文件的，都没有。
    public func candidates(at path: String) -> [Candidate] {
        let spot = Spot(path, home: home)
        if spot.name.isEmpty || kept.contains(spot.lower) || clouds.contains(Self.parent(of: spot.lower)) || Packages.contains(spot.name) { return [] }
        var found: [Candidate] = []
        for slot in Self.index.exact[spot.name.lowercased()] ?? Self.index.loose {
            let rule = CacheRule.all[slot.rule], item = rule.cases[slot.item]
            guard !off.contains(rule.group), item.matches.contains(where: { spot.fits($0, isExact: item.isCaseSensitive) }), !item.except.contains(where: { spot.fits($0, isExact: item.isCaseSensitive) }) else { continue }
            if found.last?.rule.id == rule.id { found[found.count - 1].cases.append(item) } else { found.append(Candidate(rule: rule, cases: [item])) }
        }
        return found
    }

    private func first(_ candidates: [Candidate], at path: String, in scope: CacheScope, _ moment: CacheMoment, _ signs: CacheSigns) -> CacheRule? {
        if scope.isCache || path == scope.base { return nil }
        let countsBeside = !common.contains(Self.parent(of: path).lowercased())
        func sure<T>(_ answer: T?) throws -> T { if let answer { answer } else { throw Unknown() } }
        func isInside(_ name: String) throws -> Bool { try sure(signs.inside(name)) }
        // 列一次要读一次盘，几种写法、几种标志共用这一份。
        var listed: [String]?
        func names() throws -> [String] {
            if let listed { return listed }
            let list = try sure(signs.names())
            listed = list
            return list
        }
        func isMet(_ sign: Sign) throws -> Bool {
            guard try sign.beside.allSatisfy({ try countsBeside && sure(signs.beside($0)) }), try sign.inside.allSatisfy(isInside) else { return false }
            if let tag = sign.tag {
                let start = Data(tag.prefix.utf8)
                guard try isInside(tag.file), try sure(signs.head(tag.file, start.count)).starts(with: start) else { return false }
            }
            return try !sign.insideAbsent.contains { name in
                guard name.hasPrefix("*") else { return try isInside(name) }
                let suffix = name.dropFirst().lowercased()
                return try names().contains { $0.lowercased().hasSuffix(suffix) }
            }
        }
        // 只要有一问答不上来，就当它是普通文件夹：多几行好过丢文件。
        return try? candidates.first { candidate in
            try candidate.cases.contains { item in try (moment == .whole || !item.looksInside) && (item.signs.isEmpty || item.signs.contains(where: isMet)) }
        }.flatMap { try isInside(".git") ? nil : $0.rule }
    }
    private static func parent(of path: String) -> String { path.lastIndex(of: "/").map { String(path[..<$0]) } ?? "" }

    private struct Slot: Hashable { var rule: Int, item: Int }
    /// 按最后一段的名称找，免得每个文件夹都把整张表比一遍。都照表的次序，`exact` 里已经并进了 `loose`。
    private static let index: (exact: [String: [Slot]], loose: [Slot]) = {
        var exact: [String: [Slot]] = [:], loose: [Slot] = []
        for (i, rule) in CacheRule.all.enumerated() {
            for (j, item) in rule.cases.enumerated() {
                for match in item.matches {
                    switch match {
                    case .name(let name), .nested(_, let name): exact[name.lowercased(), default: []].append(Slot(rule: i, item: j))
                    case .home(let path):
                        let name = path.split(separator: "/").last!.lowercased()
                        if name.contains("*") { loose.append(Slot(rule: i, item: j)) } else { exact[name, default: []].append(Slot(rule: i, item: j)) }
                    case .any, .prefix, .suffix: loose.append(Slot(rule: i, item: j))
                    }
                }
            }
        }
        func inOrder(_ slots: [Slot]) -> [Slot] { Set(slots).sorted { ($0.rule, $0.item) < ($1.rule, $1.item) } }
        return (exact.mapValues { inOrder($0 + loose) }, inOrder(loose))
    }()
}

/// 一条路径，用来与表里的写法比。
private struct Spot {
    let name: String, parent: String, lower: String
    /// 小写。
    private let home: String
    init(_ path: String, home: String) {
        let parts = path.split(separator: "/").suffix(2)
        name = parts.last.map(String.init) ?? ""; parent = parts.count == 2 ? String(parts.first!) : ""
        lower = path.lowercased(); self.home = home
    }
    func fits(_ match: Case.Match, isExact: Bool) -> Bool {
        func fold(_ text: String) -> String { isExact ? text : text.lowercased() }
        switch match {
        case .any: return true
        case .name(let text): return fold(name) == fold(text)
        case .prefix(let text): return fold(name).hasPrefix(fold(text))
        case .suffix(let text): return fold(name).hasSuffix(fold(text))
        case .nested(let above, let text): return fold(parent) == fold(above) && fold(name) == fold(text)
        case .home(let path):
            guard lower.hasPrefix(home + "/") else { return false }
            let wanted = path.lowercased().split(separator: "/"), parts = lower.dropFirst(home.count).split(separator: "/")
            return wanted.count == parts.count && zip(wanted, parts).allSatisfy { wanted, part in
                guard let star = wanted.firstIndex(of: "*") else { return wanted == part }
                let head = wanted[..<star], tail = wanted[wanted.index(after: star)...]
                return part.count >= head.count + tail.count && part.hasPrefix(head) && part.hasSuffix(tail)
            }
        }
    }
}
private extension Case.Match {
    var spelling: String {
        switch self {
        case .any: "any"
        case .name(let text): "name \(text)"
        case .prefix(let text): "prefix \(text)"
        case .suffix(let text): "suffix \(text)"
        case .nested(let above, let text): "nested \(above)/\(text)"
        case .home(let path): "home \(path)"
        }
    }
}

// MARK: 规则表

/// 照表里的写法：`~/` 开头是固定位置，含斜杠是父名加子名，其余是名称。
private func names(_ list: String...) -> [Case.Match] {
    list.map { text in
        if text.hasPrefix("~/") { return .home(String(text.dropFirst(2))) }
        let parts = text.split(separator: "/").map(String.init)
        return parts.count == 2 ? .nested(parts[0], parts[1]) : .name(text)
    }
}
/// 旁边有其中任一个。
private func beside(_ list: String...) -> [Sign] { list.map { Sign(beside: [$0]) } }
/// 里面有其中任一个。
private func inside(_ list: String..., absent: [String] = []) -> [Sign] { list.map { Sign(inside: [$0], insideAbsent: absent) } }
private func rule(_ id: String, _ group: CacheRule.Group, _ matches: [Case.Match], signs: [Sign] = [], keepsTopFiles: Bool = false) -> CacheRule {
    CacheRule(id: id, group: group, cases: [Case(matches: matches, signs: signs)], keepsTopFiles: keepsTopFiles)
}

extension CacheRule {
    public static let all: [CacheRule] = [
        rule("bower", .web, names("bower_components", "jspm_packages")),
        rule("web-framework", .web, names(".next", ".nuxt", ".nitro", ".svelte-kit", ".astro", ".angular", ".docusaurus")),
        rule("web-tools", .web, names(".turbo", ".parcel-cache", ".vite", ".nyc_output", ".fusebox", ".expo", ".metro", ".vscode-test", ".pnpm-store", ".sass-cache")),
        rule("web-output", .web, names(".output", "storybook-static", ".temp", ".cache"), signs: beside("package.json")),
        rule("web-nested", .web, names(".nx/cache", ".nx/workspace-data", ".yarn/cache", ".yarn/unplugged", ".vitepress/cache", ".vitepress/dist", ".vuepress/dist")),
        rule("web-dist", .web, names("dist"), signs: beside("package.json"), keepsTopFiles: true),
        rule("web-build", .web, names("build"), signs: ["asset-manifest.json", "index.html"].map { Sign(beside: ["package.json"], inside: [$0]) }),
        rule("web-export", .web, names("out"), signs: inside("_next")),
        rule("web-coverage", .web, names("coverage"), signs: inside("lcov.info", "coverage-final.json", "coverage-summary.json", "clover.xml", "lcov-report")),
        rule("web-home", .web, names("~/.npm/_cacache", "~/.npm/_npx", "~/.bun/install/cache", "~/.yarn/berry/cache", "~/Library/pnpm/store", "~/.nvm/versions")),

        rule("py-cache", .python, names("__pycache__", "__pypackages__", ".mypy_cache", ".pytest_cache", ".ruff_cache", ".hypothesis", ".pytype", ".pyre", "htmlcov", ".ipynb_checkpoints")),
        rule("py-tools", .python, names(".tox", ".nox", ".eggs", ".pybuilder", ".pdm-build", "site-packages") + [.suffix(".egg-info")]),
        rule("py-venv", .python, names(".venv", "venv", "env", ".env"), signs: inside("pyvenv.cfg")),
        rule("py-conda", .python, [.any], signs: inside("conda-meta/history", absent: ["environment.yml", "pyproject.toml", "setup.py", "package.json"])),
        rule("py-dist", .python, names("dist"), signs: beside("setup.py", "pyproject.toml"), keepsTopFiles: true),
        rule("py-build", .python, names("build"), signs: beside("setup.py")),
        rule("py-home", .python, names("~/.pyenv/versions", "~/.local/share/uv/python", "~/.local/share/uv/tools", "~/.conda/pkgs", "~/anaconda3/pkgs", "~/miniconda3/pkgs", "~/miniforge3/pkgs")),

        rule("rust-target", .rust, names("target"), signs: beside("Cargo.toml") + inside(".rustc_info.json")),
        rule("rust-home", .rust, names("~/.cargo/registry", "~/.cargo/git", "~/.rustup/toolchains")),

        rule("go-vendor", .go, names("vendor"), signs: ["go.mod", "go.work"].map { Sign(beside: [$0], inside: ["modules.txt"]) }),
        rule("go-home", .go, names("~/go/pkg/mod")),

        CacheRule(id: "gradle-project", group: .jvm, cases: [Case(matches: names(".gradle", ".kotlin", ".cxx", ".externalNativeBuild"), except: names("~/.gradle"))]),
        rule("gradle-build", .jvm, names("build"), signs: beside("build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts")),
        rule("jvm-target", .jvm, names("target"), signs: beside("pom.xml", "build.sbt", "project.clj", "deps.edn")),
        rule("jvm-tools", .jvm, names(".bloop", ".metals", ".cpcache", ".shadow-cljs")),
        rule("idea-out", .jvm, names("out"), signs: [Sign(beside: [".idea"], inside: ["production"])]),
        rule("jvm-home", .jvm, names("~/.gradle/caches", "~/.gradle/wrapper", "~/.gradle/jdks", "~/.gradle/daemon", "~/.m2/repository", "~/.sbt/boot", "~/.konan", "~/Library/Android/sdk", "~/.android/avd")),

        rule("xcode-derived", .apple, names("DerivedData", "xcuserdata")),
        rule("xcode-build", .apple, [.any], signs: inside("ModuleCache.noindex", "CompilationCache.noindex", absent: ["*.xcodeproj", "*.xcworkspace", "Package.swift"])),
        rule("pods", .apple, names("Pods"), signs: beside("Podfile") + inside("Manifest.lock")),
        rule("carthage", .apple, names("Carthage/Build")),
        rule("apple-home", .apple, names("~/Library/Developer/Xcode/DerivedData", "~/Library/Developer/Xcode/DocumentationCache", "~/Library/Developer/Xcode/*DeviceSupport", "~/Library/Developer/CoreSimulator/Devices", "~/.cocoapods/repos")),

        rule("cmake-named", .cpp, names("CMakeFiles", "vcpkg_installed", ".cache/clangd") + [.prefix("cmake-build-")]),
        rule("cmake-build", .cpp, names("build", "out") + [.prefix("build-")], signs: inside("CMakeCache.txt", absent: ["CMakeLists.txt"])),

        rule("dart-tool", .dart, names(".dart_tool")),
        rule("flutter-build", .dart, names("build"), signs: beside("pubspec.yaml")),
        rule("dart-home", .dart, names("~/.pub-cache/hosted", "~/.pub-cache/git", "~/fvm/versions")),

        CacheRule(id: "unity", group: .game, cases: [Case(matches: names("Library", "Temp", "Obj", "Logs", "MemoryCaptures"), isCaseSensitive: true, signs: [Sign(beside: ["Assets", "ProjectSettings/ProjectVersion.txt"])])]),
        rule("game-named", .game, names("DerivedDataCache", ".godot")),

        rule("vcs", .other, names(".hg", ".svn", ".jj")),
        rule("infra", .other, names(".terraform", ".terragrunt-cache", "cdk.out", ".vagrant")),
        CacheRule(id: "dotnet", group: .other, cases: [Case(matches: names(".vs")), Case(matches: names("obj"), signs: inside("project.assets.json"))]),
        rule("php-vendor", .other, names("vendor"), signs: [Sign(beside: ["composer.json"], inside: ["autoload.php"])]),
        rule("ruby-bundle", .other, names("vendor/bundle")),
        rule("functional", .other, names("dist-newstyle", ".stack-work", "elm-stuff", ".zig-cache", "zig-cache", ".elixir_ls", ".lexical", "_opam")),
        rule("beam-build", .other, names("_build", "deps"), signs: beside("mix.exs")),
        rule("dune-build", .other, names("_build"), signs: beside("dune-project")),
        rule("r-library", .other, names("renv/library")),
        rule("tagged", .other, [.any], signs: [Sign(tag: Sign.Tag(file: "CACHEDIR.TAG", prefix: "Signature: 8a477f597d28d172789f06886806bc55"))]),
        rule("other-home", .other, names("~/.cache", "~/Library/Caches", "~/Library/Logs", "~/.Trash", "~/.nuget/packages", "~/.ollama/models", "~/.vscode/extensions", "~/.cursor/extensions", "~/.rbenv/versions",
                                         "~/.stack/snapshots", "~/.stack/programs", "~/.vagrant.d/boxes", "~/.minikube/cache", "~/.kube/cache", "~/OrbStack", "~/Library/Containers/com.docker.docker/Data/vms",
                                         "~/Library/Containers/*/Data/Library/Caches", "~/Library/Group Containers/*/Library/Caches")),
    ]
}
