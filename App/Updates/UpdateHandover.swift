import Foundation

/// 新旧两版在磁盘上的交接：新版报到，旧版撤回，退回后留话。
///
/// 报到的写法是两个不同版本之间的约定，以后不能改，否则旧版等不到新版：
/// 1. 旧版在 `folder` 里建空文件 `<记号>.<版本>-<构建号>.waiting`，再带着 `--update-ticket=<记号>` 打开新版。
/// 2. 新版用自己的版本拼出这个名字，改名成 `….arrived`，就算报到。
/// 3. 旧版不等了就删掉 `….waiting`。改名与删除只有一个做得成，不会一边算报到、一边算没报到。
struct UpdateHandover: Sendable {
    /// 一次更新一张，记号只用一次。
    struct Ticket: Equatable, Sendable {
        let token: String, edition: String
        /// 带横线，否则系统会当成要打开的文件；写成一个参数，也不会被当成临时的偏好。
        var argument: String { UpdateHandover.flag + token }
    }
    static let flag = "--update-ticket="
    private static let notice = "notice.json"
    let folder: URL

    static func edition(_ version: String, _ build: String) -> String { "\(version)-\(build)" }

    // MARK: 旧版这一边

    /// 上一次剩下的先清掉。报过到的票留着：正在运行的这一份可能就是带着它启动的，见 `stage(of:)`。
    func issue(for edition: String) throws -> Ticket {
        let ticket = Ticket(token: UUID().uuidString, edition: edition)
        clear { $0.hasSuffix(".\(Step.arrived)") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: file(ticket, .waiting), options: .withoutOverwriting)
        return ticket
    }
    func hasArrived(_ ticket: Ticket) -> Bool { access(file(ticket, .arrived).path, F_OK) == 0 }
    /// 不等了。返回真即它刚好先报到了，那就不能退回。
    func revoke(_ ticket: Ticket) -> Bool { unlink(file(ticket, .waiting).path) != 0 && hasArrived(ticket) }
    /// 留给重新打开的这一版看。写不进去就没有这句话，不影响使用。
    func leave(_ notice: UpdateNotice) { try? JSONEncoder().encode(notice).write(to: folder.appending(path: Self.notice), options: .atomic) }

    // MARK: 刚启动的这一边

    static func token(in arguments: [String]) -> String? {
        arguments.lazy.filter { $0.hasPrefix(flag) }.map { String($0.dropFirst(flag.count)) }.first { UUID(uuidString: $0) != nil }
    }
    /// 带着票启动的，这张票现在怎样。
    enum Stage { case awaited, used, revoked }
    func stage(of ticket: Ticket) -> Stage {
        // 报过到的还在：系统设置里的「退出并重新打开」会照原来的参数再开一份，那是一次平常的启动。
        if hasArrived(ticket) { return .used }
        return access(file(ticket, .waiting).path, F_OK) == 0 ? .awaited : .revoked
    }
    /// 报到。返回假即旧版已经不等了，这一份要马上退出，什么功能都不能启动。
    func arrive(_ ticket: Ticket) -> Bool { rename(file(ticket, .waiting).path, file(ticket, .arrived).path) == 0 }

    /// 更新之后第一次启动时收拾：取走留给 `edition` 的话，删掉用过的文件。平时目录是空的，返回空。
    /// - Parameter ticket: 自己报到用的那张，留着给旧版看，也留给「退出并重新打开」。以后不带票的启动会删掉它。
    func settle(as edition: String, keeping ticket: Ticket?) -> (hadUpdate: Bool, notice: UpdateNotice?) {
        let kept = ticket.map { file($0, .arrived).lastPathComponent }
        guard !files.isEmpty else { return (false, nil) }
        let notice = (try? Data(contentsOf: folder.appending(path: Self.notice))).flatMap { try? JSONDecoder().decode(UpdateNotice.self, from: $0) }
        clear { $0 == kept }
        // 写下这句话之后、换回来之前断电，启动的就还是新版，不能对它说「已退回」。
        return (true, notice?.kept == edition ? notice : nil)
    }

    private enum Step { case waiting, arrived }
    private var files: [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }
    private func clear(except isKept: (String) -> Bool) { for name in files where !isKept(name) { try? FileManager.default.removeItem(at: folder.appending(path: name)) } }
    private func file(_ ticket: Ticket, _ step: Step) -> URL { folder.appending(path: "\(ticket.token).\(ticket.edition).\(step)") }
}

/// 没装成，留给重新打开的旧版的话。
struct UpdateNotice: Codable, Equatable, Sendable {
    enum Reason: String, Codable, Sendable {
        /// 新版没有起来，已经换回来。
        case rolledBack
        /// 系统不让替换，没有动过。
        case denied
        /// 临到替换时，下载的那一份与核对过的不同，没有装。
        case rejected
    }
    var reason: Reason
    /// 没装成的版本，如 `0.3.0`。
    var version: String
    /// 这句话是留给哪一版的，写法同 `UpdateHandover.edition`。
    var kept: String
    /// 下载好的新版本，`denied` 时还在，可以在访达中显示。
    var package: URL?
}
