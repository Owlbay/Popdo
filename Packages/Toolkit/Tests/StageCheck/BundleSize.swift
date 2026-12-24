import Foundation

/// 安装体积：签名后 .app 里普通文件的逻辑字节数。
public struct BundleSize: Codable, Sendable, Equatable {
    public static let budget = 35 * 1_048_576
    public var total: Int
    /// 图标资源单列：换图标带来的变化不该算到某个功能头上。
    public var icons: Int
    /// 空宿主构建的总量；没构建时为 nil。
    public var emptyHost: Int?
    /// 可执行文件里各模块占的字节，来自链接映射。
    public var modules: [String: Int]
    public init(total: Int, icons: Int, emptyHost: Int? = nil, modules: [String: Int] = [:]) { self.total = total; self.icons = icons; self.emptyHost = emptyHost; self.modules = modules }

    public static func measure(_ app: URL) throws -> BundleSize {
        var size = BundleSize(total: 0, icons: 0)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        for case let url as URL in FileManager.default.enumerator(at: app, includingPropertiesForKeys: Array(keys)) ?? .init() {
            let values = try url.resourceValues(forKeys: keys)
            guard values.isRegularFile == true, let bytes = values.fileSize else { continue }
            size.total += bytes
            if url.pathExtension == "icns" || url.lastPathComponent == "Assets.car" { size.icons += bytes }
        }
        guard size.total > 0 else { throw StageError("\(app.path) 里没有文件") }
        return size
    }

    /// 链接映射按模块归并。包里每个目标合成一个 `<模块>.o`；应用自己的源文件各一个 .o，都归「应用外壳」。
    public static func modules(linkMap text: String) -> [String: Int] {
        enum Part { case none, objects, sections, symbols }
        var part = Part.none, owner: [Substring: String] = [:], zeroFill: [Range<UInt64>] = [], sizes: [String: Int] = [:]
        func hex(_ text: Substring) -> UInt64? { UInt64(text.dropFirst(2), radix: 16) }
        for line in text.split(separator: "\n") {
            if line.hasPrefix("# ") {
                switch line {
                case "# Object files:": part = .objects
                case "# Sections:": part = .sections
                case "# Symbols:": part = .symbols
                case "# Dead Stripped Symbols:": part = .none
                default: break
                }
                continue
            }
            switch part {
            case .none: continue
            case .objects:
                guard let end = line.firstIndex(of: "]") else { continue }
                let path = line[line.index(after: end)...].drop { $0 == " " }, file = path.split(separator: "/").last ?? path
                owner[line[...end]] = !file.hasSuffix(".o") ? "系统与链接器" : path.contains("/Objects-normal/") ? "应用外壳" : String(file.dropLast(2))
            case .sections:
                let fields = line.split(separator: "\t")
                // 只在内存里占地方，文件里没有。
                if fields.count > 3, ["__bss", "__common", "__thread_bss"].contains(fields[3]), let start = hex(fields[0]), let size = hex(fields[1]) { zeroFill.append(start..<(start + size)) }
            case .symbols:
                let fields = line.split(separator: "\t", maxSplits: 2)
                guard fields.count == 3, let start = hex(fields[0]), let size = hex(fields[1]), let end = fields[2].firstIndex(of: "]"),
                      !zeroFill.contains(where: { $0.contains(start) }) else { continue }
                sizes[owner[fields[2][...end]] ?? "系统与链接器", default: 0] += Int(size)
            }
        }
        return sizes
    }
}

public struct StageError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}
