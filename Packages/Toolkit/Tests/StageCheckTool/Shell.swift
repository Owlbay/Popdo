import CoreGraphics
import Foundation
import StageCheck

/// 跑一个命令直到结束，返回标准输出；失败时抛出它的错误输出末尾。
@discardableResult func shell(_ command: String, _ arguments: [String], in folder: URL? = nil, log: URL? = nil) throws -> String {
    let process = Process(), output = Pipe()
    process.executableURL = URL(filePath: command)
    process.arguments = arguments
    process.currentDirectoryURL = folder
    if let log {
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let file = try FileHandle(forWritingTo: log)
        process.standardOutput = file; process.standardError = file
    } else { process.standardOutput = output; process.standardError = FileHandle.nullDevice }
    try process.run()
    let data = log == nil ? output.fileHandleForReading.readDataToEndOfFile() : Data()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw StageError("\(([command] + arguments).joined(separator: " ").prefix(200)) 失败（\(process.terminationStatus)）" + (log.map { "，见 \($0.path)" } ?? ""))
    }
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

func say(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }

/// `名字 值` 形式的参数。
struct Options {
    private var values: [String: [String]] = [:]
    init(_ arguments: ArraySlice<String>, allowed: Set<String>) throws {
        var rest = arguments
        while let name = rest.popFirst() {
            guard name.hasPrefix("--"), allowed.contains(String(name.dropFirst(2))) else { throw StageError("不认识的参数 \(name)") }
            guard let value = rest.popFirst() else { throw StageError("\(name) 后面要有值") }
            values[String(name.dropFirst(2)), default: []].append(value)
        }
    }
    subscript(name: String) -> String? { values[name]?.last }
    /// 可以写好几次的参数。
    func all(_ name: String) -> [String] { values[name] ?? [] }
    func number(_ name: String, or fallback: Int) throws -> Int {
        guard let text = self[name] else { return fallback }
        guard let value = Int(text), value >= 0 else { throw StageError("--\(name) 要是数字") }
        return value
    }
    func list(_ name: String) -> [String]? { self[name]?.split(separator: ",").map(String.init) }
    func url(_ name: String) -> URL? { self[name].map { URL(filePath: $0) } }
}

extension Environment {
    static func current() -> Environment {
        func text(_ name: String) -> String {
            var size = 0
            sysctlbyname(name, nil, &size, nil, 0)
            var buffer = [UInt8](repeating: 0, count: size)
            sysctlbyname(name, &buffer, &size, nil, 0)
            return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
        let info = ProcessInfo.processInfo, system = info.operatingSystemVersion, screen = CGMainDisplayID(), mode = CGDisplayCopyDisplayMode(screen)
        let power = (try? shell("/usr/bin/pmset", ["-g", "ps"])) ?? ""
        return Environment(chip: text("machdep.cpu.brand_string"), memoryGiB: Int(info.physicalMemory >> 30), system: "\(system.majorVersion).\(system.minorVersion)",
                           isLowPower: info.isLowPowerModeEnabled, power: power.contains("AC Power") ? "接电" : "电池",
                           display: mode.map { "主屏 \($0.pixelWidth)×\($0.pixelHeight)，\(Int($0.refreshRate)) Hz" } ?? "没有显示器")
    }
}
