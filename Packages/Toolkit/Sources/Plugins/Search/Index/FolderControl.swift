import Contracts
import Foundation
import SearchCommon
import Synchronization

/// 只传搜索目录请求。工具进程没有写索引的入口，应用不接受动作名、SQL 或任意偏好键。
package struct FolderCommand: Codable, Sendable {
    package enum Action: String, Codable, Sendable {
        case status = "index_status", add = "add_index_folder", remove = "remove_index_folder"
        case pause = "pause_index_folder", resume = "resume_index_folder", relink = "relink_index_folder"
        case exclude = "exclude_index_folder", unexclude = "unexclude_index_folder"
        case refresh = "refresh_index_folder", rebuild = "rebuild_index_folder"

        package var needsConfirmation: Bool { self == .remove || self == .relink || self == .rebuild }
        /// 会让工具看得到更多的，每次都由用户在应用里答应。
        package var asksUser: Bool { self == .add || self == .relink || self == .unexclude }
        /// 从发出到答复最多等几秒。要问用户的久一些，但要短于客户端常见的 60 秒。
        package var limit: TimeInterval { asksUser ? 45 : 6 }
    }
    let action: Action, path: String?, newPath: String?, confirm: Bool
    /// 过了它工具就不等了。排在别的请求后面、轮到时已经过期的不再做，也不再弹窗问。
    let deadline: Date

    package init(_ action: Action, path: String? = nil, newPath: String? = nil, confirm: Bool = false, within limit: TimeInterval? = nil) {
        self.action = action; self.path = path; self.newPath = newPath; self.confirm = confirm
        deadline = Date(timeIntervalSinceNow: limit ?? action.limit)
    }

    package struct Reply: Codable, Sendable {
        package var error: String?
        var path: String?, id: UUID?, changed: Bool?, queued: Bool?
        var roots: [Row]?, items: Int?, indexBytes: Int64?, managementAvailable: Bool?
        struct Row: Codable, Sendable {
            let id: UUID, path: String, state: String, paused: Bool, items: Int, checkedAt: String?, watched: Bool?, unreadable: Int?
        }
        package static func status(_ records: [RootRecord], rows: [RootStatus], live: Bool) -> Self {
            let roots = records.map { root in
                let row = rows.first { $0.id == root.id }
                return Row(id: root.id, path: row?.path ?? root.path, state: row.map { String(describing: $0.display) } ?? (root.isPaused ? "paused" : "checking"),
                           paused: root.isPaused, items: row?.count ?? 0, checkedAt: row?.checkedAt?.ISO8601Format(),
                           watched: live ? row?.isWatched : nil, unreadable: row?.unreadable?.count)
            }
            return Self(roots: roots, items: roots.reduce(0) { $0 + $1.items }, indexBytes: rows.reduce(0) { $0 + $1.bytes }, managementAvailable: live)
        }
    }

    @concurrent package func send(key: URL) async throws -> Reply? {
        guard let name = FolderControl.name(key), let port = CFMessagePortCreateRemote(nil, name) else { return nil }
        let data = try JSONEncoder().encode(self)
        try Task.checkCancellation()
        var result: Unmanaged<CFData>?
        let code = CFMessagePortSendRequest(port, 1, data as CFData, 1, max(deadline.timeIntervalSinceNow, 0) + 2, CFRunLoopMode.defaultMode.rawValue, &result)
        guard code == kCFMessagePortSuccess, let reply = result?.takeRetainedValue() else { return Reply(error: "request_timeout") }
        return try JSONDecoder().decode(Reply.self, from: reply as Data)
    }
}

/// 安装工具时才创建个人的随机端口名。未安装时应用不监听。只在专用串行队列等回执。
public final class FolderControl: Sendable {
    private let context: @MainActor @Sendable () -> SettingsContext?
    private init(_ context: @escaping @MainActor @Sendable () -> SettingsContext?) { self.context = context }

    fileprivate static func name(_ key: URL) -> CFString? {
        guard let text = try? String(contentsOf: key, encoding: .utf8),
              let id = UUID(uuidString: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return "local.popdo.folders.v1.\(id.uuidString)" as CFString
    }

    public static func listen(key: URL, context: @escaping @MainActor @Sendable () -> SettingsContext?) -> Subscription? {
        guard let name = name(key) else { return nil }
        let service = FolderControl(context)
        var info = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(service).toOpaque(), retain: {
            _ = Unmanaged<FolderControl>.fromOpaque($0!).retain()
            return $0
        }, release: { Unmanaged<FolderControl>.fromOpaque($0!).release() }, copyDescription: nil)
        let port = withExtendedLifetime(service) {
            CFMessagePortCreateLocal(nil, name, { _, id, bytes, pointer in
                guard id == 1, let pointer, let bytes, CFDataGetLength(bytes) <= 65_536,
                      let request = try? JSONDecoder().decode(FolderCommand.self, from: bytes as Data) else { return nil }
                let service = Unmanaged<FolderControl>.fromOpaque(pointer).takeUnretainedValue()
                let remaining = min(request.deadline.timeIntervalSinceNow, request.action.limit)
                guard remaining > 0 else { return (try? JSONEncoder().encode(FolderCommand.Reply(error: "expired"))).map { Unmanaged.passRetained($0 as CFData) } }
                let result = Mutex<FolderCommand.Reply?>(nil), done = DispatchSemaphore(value: 0)
                let task = Task { @MainActor in
                    let reply = await service.run(request)
                    result.withLock { $0 = reply }
                    done.signal()
                }
                if done.wait(timeout: .now() + remaining) != .success {
                    task.cancel()
                    // 收起询问窗后很快就有准话：没有更改。
                    _ = done.wait(timeout: .now() + 1)
                }
                let reply = result.withLock { $0 } ?? FolderCommand.Reply(error: "request_timeout")
                guard let data = try? JSONEncoder().encode(reply) else { return nil }
                return Unmanaged.passRetained(data as CFData)
            }, &info, nil)
        }
        guard let port else { return nil }
        CFMessagePortSetDispatchQueue(port, DispatchQueue(label: "local.popdo.folders", qos: .utility))
        return Subscription { CFMessagePortInvalidate(port) }
    }

    @MainActor private func run(_ request: FolderCommand) async -> FolderCommand.Reply {
        guard let context = context() else { return .init(error: "files_off") }
        defer { context.close() }
        return await request.apply(to: context)
    }
}
