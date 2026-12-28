/// 核对没通过的原因。显示时怎么说由界面定，这里不带文字。
public enum UpdateError: Error, Equatable, Sendable {
    /// 发布列表的格式不认得。
    case unreadableList
    /// 签名不对、签名文件不成样子，或不是这把钥匙签的。
    case badSignature
    /// 以下几种都是签名对了以后才查出来的。
    case unreadableManifest
    case unknownFormat(Int)
    /// 清单写的版本或压缩包名，与发布的标签对不上。
    case wrongRelease
    case notNewer
    case systemTooOld(needs: SystemVersion)
}
