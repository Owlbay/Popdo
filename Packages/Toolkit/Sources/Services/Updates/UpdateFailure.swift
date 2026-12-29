import Foundation

/// 关于页上写的失败（规格第 7 节），每种对应一句话和至多一个按钮。
public enum UpdateFailure: Equatable, Sendable {
    /// 没有网络，或下载到一半断了。
    case offline
    /// GitHub 限制了检查次数。
    case rateLimited
    /// 仓库读不到，或格式不认得。
    case unreadable
    /// 验签或核对不过，没有安装。
    case rejected(AppVersion)
    /// 要留出这么多字节。
    case diskFull(needs: Int)
    case systemTooOld(AppVersion, needs: SystemVersion)
    /// 系统不让替换，原来的应用没有动。
    case replaceDenied
    /// 新版没有起来，已经换回当前版本。
    case rolledBack(AppVersion)

    public enum Remedy: Equatable, Sendable { case retry, openPage, reveal }
    /// 旁边放什么按钮，没有就是空。
    public var remedy: Remedy? {
        switch self {
        case .offline, .diskFull: .retry
        case .unreadable, .rejected, .rolledBack: .openPage
        case .replaceDenied: .reveal
        case .rateLimited, .systemTooOld: nil
        }
    }

    /// 读发布列表时出的错。
    init(checking error: any Error) { self = Self.network(error, isDownload: false) ?? .unreadable }
    /// 下载与核对时出的错。
    init(updating error: any Error, to version: AppVersion) {
        self = Self.network(error, isDownload: true) ?? {
            switch error as? UpdateError {
            case .unreadableManifest, .unknownFormat: .unreadable
            case .systemTooOld(let needs): .systemTooOld(version, needs: needs)
            case .diskFull(let needs): .diskFull(needs: needs)
            default: .rejected(version)
            }
        }()
    }
    private static func network(_ error: any Error, isDownload: Bool) -> Self? {
        if let error = error as? UpdateError {
            guard case .status(let status) = error else { return nil }
            return [403, 429].contains(status) ? .rateLimited : .unreadable
        }
        guard let error = error as? URLError else { return nil }
        return switch error.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .networkConnectionLost: .offline
        // 有网却连不上 GitHub 时，检查也会超时，不能说成没有网络；下载时已经连上过，超时就是断了。
        case .timedOut where isDownload: .offline
        default: .unreadable
        }
    }
}
