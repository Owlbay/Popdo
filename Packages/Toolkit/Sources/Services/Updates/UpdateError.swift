/// 检查、下载、核对没通过的具体原因。给人看的归成 `UpdateFailure`。
public enum UpdateError: Error, Equatable, Sendable {
    // 网络。连不上、断线、取消照系统的错误抛。
    /// 不是 200 的回应。
    case status(Int)
    /// 要去的地址不在名单里、不是 https，或带着端口、用户名。
    case blockedAddress
    case tooManyRedirects
    /// 正文超过上限，已经断开。
    case tooLarge

    /// 发布列表的格式不认得。
    case unreadableList
    /// 签名不对、签名文件不成样子，或不是这把钥匙签的。
    case badSignature
    // 以下几种都是签名对了以后才查出来的。
    case unreadableManifest
    case unknownFormat(Int)
    /// 清单写的版本或压缩包名，与发布的标签对不上。
    case wrongRelease
    case notNewer
    case systemTooOld(needs: SystemVersion)

    /// 下载的文件大小或 SHA-256 与写定的不同。
    case wrongArchive
    /// 压缩包读不懂，里面不只一个 `Popdo.app`，或有路径、符号链接指到外面。
    case badArchive
    /// 应用包的标识、版本、构建号与清单不同，或不含 arm64。
    case wrongPackage
    /// 应用包的代码签名不完整。
    case brokenCode
    /// 磁盘不够，要留出这么多字节。
    case diskFull(needs: Int)
}
