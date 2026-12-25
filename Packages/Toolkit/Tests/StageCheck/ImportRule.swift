import Foundation

/// 谁能导入谁（MOD-06）。规则只有这一份：`DependencyTests` 用它查现有源码，检查工具与 `ReleaseMatrix` 也用它。
public enum ImportRule {
    /// 本包模块名 → 相对 Sources 的目录。组件模块名 = 插件目录名 + 组件目录名。
    public static func modules(in sources: URL) -> [String: String] {
        func children(_ path: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: sources.appending(path: path).path)) ?? []).filter { !$0.hasPrefix(".") }
        }
        var found: [String: String] = [:]
        for layer in ["Core", "Services", "Shared"] {
            for name in children(layer) { found[name] = "\(layer)/\(name)" }
        }
        for plugin in children("Plugins") { for name in children("Plugins/\(plugin)") { found[plugin + name] = "Plugins/\(plugin)/\(name)" } }
        return found
    }
    public static func swiftFiles(in directory: URL) -> [(name: String, text: String)] {
        swiftURLs(in: directory).compactMap { url in (try? String(contentsOf: url, encoding: .utf8)).map { (url.lastPathComponent, $0) } }
    }
    static func swiftURLs(in directory: URL) -> [URL] {
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return files.filter { $0.pathExtension == "swift" }
    }
    public static func imports(of text: String) -> Set<String> {
        Set(text.matches(of: /(?m)^\s*(?:@\w+(?:\(\w+\))?\s+)*(?:(?:public|package|internal|private|fileprivate)\s+)?import\s+(\w+)/).map { String($0.1) })
    }

    /// `module` 能不能导入 `used`。两者都是 `modules` 里的名字；系统框架不归这里管。
    /// - Parameter manifest: `Package.swift` 的全文，组件能用哪些服务以它声明的为准。
    public static func allows(_ module: String, importing used: String, modules: [String: String], manifest: String) -> Bool {
        guard let path = modules[module], let target = modules[used], used != module else { return true }
        if used == "Words" { return true }
        // App 自己的字，包里谁都不用；取字这两个目标也不依赖别的。
        if used == "AppWords" || module == "Words" || module == "AppWords" { return false }
        if path.hasPrefix("Core/") { return target.hasPrefix("Core/") && module != "Contracts" }
        if path.hasPrefix("Services/") { return used == "Contracts" || used == "Look" || target.hasPrefix("Services/") }
        if path.hasPrefix("Shared/") { return used == "Contracts" || target.hasPrefix("Services/") || target.hasPrefix("Shared/") }
        // 组件：契约、同插件的 Common，以及在 Package.swift 里为它声明过的服务。原始帧只给选区服务。
        if used == "Contracts" { return true }
        if target.hasSuffix("/Common") { return target.split(separator: "/")[1] == path.split(separator: "/")[1] }
        return !target.hasPrefix("Core/") && !target.hasPrefix("Plugins/") && used != "StillCapture"
            && manifest.split(separator: "\n").contains { $0.contains("component(\"\(module)\"") && $0.contains("\"\(used)\"") }
    }
    /// 一个模块的源码里不该有的导入，已排序。
    public static func violations(of module: String, sources texts: [String], modules: [String: String], manifest: String) -> [String] {
        texts.reduce(into: Set()) { $0.formUnion(imports(of: $1)) }
            .filter { modules[$0] != nil && !allows(module, importing: $0, modules: modules, manifest: manifest) }.sorted()
    }
}
