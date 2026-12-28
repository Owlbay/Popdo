import Foundation

/// 停下来的原因，连同该怎么办，原样写给发版的人看。
struct Stop: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// 跑一个命令直到结束，返回标准输出。它的错误输出直接显示。
@discardableResult func run(_ command: String, _ arguments: [String]) throws -> String {
    let process = Process(), output = Pipe()
    process.executableURL = URL(filePath: command)
    process.arguments = arguments
    process.standardOutput = output
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw Stop("\(([command] + arguments).joined(separator: " ")) 失败（\(process.terminationStatus)）") }
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

/// 说明写到标准错误，标准输出只留给脚本要读的结果。
func say(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }
