import Foundation

/// 照「去掉一个组件」的步骤（design.md 第 2 节）改一份拷贝，用来单独构建某个组合。只动登记与清单，别处还提到它就说明有人越界依赖。
public enum Cutout {
    /// 要去掉哪些目标：没在 `keep` 里的插件目标，加上 `without`。插件一个目标都不留时它的 Common 也去掉。
    public static func removed(keeping keep: Set<String>, without: Set<String> = [], modules: [String: String]) -> Set<String> {
        let parts = modules.filter { $0.value.hasPrefix("Plugins/") && !$0.value.hasSuffix("/Common") }
        return withCommon(Set(parts.keys).subtracting(keep).union(without), modules)
    }
    static func withCommon(_ gone: Set<String>, _ modules: [String: String]) -> Set<String> {
        func plugin(_ path: String) -> Substring { path.split(separator: "/")[1] }
        let kept = Set(modules.filter { $0.value.hasPrefix("Plugins/") && !$0.value.hasSuffix("/Common") && !gone.contains($0.key) }.map { plugin($0.value) })
        return gone.union(modules.filter { $0.value.hasSuffix("/Common") && !kept.contains(plugin($0.value)) }.keys)
    }

    /// 就地修改 `root`，返回还在别处导入这些目标的应用文件；非空就构建不过。
    @discardableResult public static func apply(_ requested: Set<String>, to root: URL) throws -> [String] {
        let files = FileManager.default, package = root.appending(path: "Packages/Toolkit"), sources = package.appending(path: "Sources")
        let modules = ImportRule.modules(in: sources), gone = withCommon(requested, modules)
        for module in gone {
            guard let path = modules[module] else { throw StageError("没有目标 \(module)") }
            try files.removeItem(at: sources.appending(path: path))
        }
        // 替身跟着它的服务走。
        for url in ImportRule.swiftURLs(in: sources.appending(path: "TestSupport")) where try !gone.isDisjoint(with: ImportRule.imports(of: String(contentsOf: url, encoding: .utf8))) { try files.removeItem(at: url) }
        try edit(package.appending(path: "Package.swift")) { self.package($0, without: gone) }

        var names: [String] = []
        for url in ImportRule.swiftURLs(in: root.appending(path: "App/Composition")) {
            let text = try String(contentsOf: url, encoding: .utf8), used = ImportRule.imports(of: text)
            guard !used.isDisjoint(with: gone) else { continue }
            if let rest = registration(text, without: gone, modules: modules) {
                try rest.write(to: url, atomically: true, encoding: .utf8)
            } else {
                names += Delivery.names(declaredIn: text)
                try files.removeItem(at: url)
            }
        }
        try edit(root.appending(path: "App/Composition/Plugins.swift")) { list($0, without: names) }
        return ImportRule.swiftFiles(in: root.appending(path: "App")).filter { !ImportRule.imports(of: $0.text).isDisjoint(with: gone) }.map(\.name).sorted()
    }
    private static func edit(_ url: URL, _ change: (String) -> String) throws {
        try change(String(contentsOf: url, encoding: .utf8)).write(to: url, atomically: true, encoding: .utf8)
    }

    /// 只列名字的行去掉名字；声明目标的行整行去掉，依赖它的测试目标随之一起去掉。
    static func package(_ text: String, without modules: Set<String>) -> String {
        var gone = modules, lines = text.components(separatedBy: "\n"), before: Int
        repeat {
            before = gone.count
            lines = lines.compactMap { line in
                let names = line.matches(of: /"(\w+)"/).map { String($0.1) }
                guard !gone.isDisjoint(with: names) else { return line }
                if line.allSatisfy({ $0.isWhitespace || $0 == "," || $0 == "\"" || $0 == "_" || $0.isLetter || $0.isNumber }) {
                    let kept = names.filter { !gone.contains($0) }
                    return kept.isEmpty ? nil : line.prefix { $0.isWhitespace } + kept.map { "\"\($0)\"," }.joined(separator: " ")
                }
                if let target = line.firstMatch(of: /(?:\w+\(|name: )"(\w+)"/) { gone.insert(String(target.1)) }
                return nil
            }
        } while gone.count != before
        return lines.joined(separator: "\n")
    }
    static func list(_ text: String, without names: [String]) -> String {
        text.components(separatedBy: "\n").compactMap { line in
            let rest = names.reduce(line) { $0.replacing(try! Regex("\\.\($1)\\b,?"), with: "") }
            return rest != line && rest.allSatisfy(\.isWhitespace) ? nil : rest
        }.joined(separator: "\n")
    }
    /// 几家共用的登记文件（如厂商清单）只去掉导入行，以及提到那一家目录名、自成一行的项；注释里提到不算。
    /// 返回 nil 表示要整份去掉：留下的只有公共部分，或者有一家找不出这样的行，只删几行会剩下半截。
    static func registration(_ text: String, without gone: Set<String>, modules: [String: String]) -> String? {
        let used = ImportRule.imports(of: text)
        guard used.contains(where: { !gone.contains($0) && modules[$0].map { $0.hasPrefix("Plugins/") && !$0.hasSuffix("/Common") } == true }) else { return nil }
        var lines = text.components(separatedBy: "\n").filter { ImportRule.imports(of: $0).isDisjoint(with: gone) }
        for module in used.intersection(gone) {
            guard let word = modules[module]?.split(separator: "/").last else { return nil }
            let own = lines.filter { ImportRule.imports(of: $0).isEmpty && code($0).contains(word) }
            guard !own.isEmpty, own.allSatisfy(isItem) else { return nil }
            lines.removeAll(where: own.contains)
        }
        return lines.joined(separator: "\n")
    }
    /// 数组里自成一行的一项：以逗号结尾，括号在这一行里配齐。
    private static func isItem(_ line: String) -> Bool {
        let code = code(line)
        return code.hasSuffix(",") && ["()", "[]", "{}"].allSatisfy { pair in code.count { $0 == pair.first } == code.count { $0 == pair.last } }
    }
    /// 一行里去掉行尾注释与空白，整行注释得到空串。
    static func code(_ line: String) -> String { line.replacing(/\s*\/\/.*/, with: "") }
}
