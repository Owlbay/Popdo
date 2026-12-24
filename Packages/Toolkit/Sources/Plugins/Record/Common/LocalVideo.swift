import AVFoundation

/// 打开本地视频只走这里：片段库、重新封装、播放、取帧都经过它。
/// 影片里可以写着「数据在另一个文件里」，也可以写成网址，这种引用一概不跟：既不去读用户没有交给我们的文件，也不联网。
/// 系统的重新封装（`AVAssetExportSession`）不理会这条限制（已实测），所以只用在片段库认过的片段上，库里不收带外部引用的。
public struct LocalVideo: Sendable, Equatable {
    public let url: URL
    /// 不是 file 地址就没有。
    public init?(_ url: URL) { guard url.isFileURL else { return nil }; self.url = url }
    public var asset: AVURLAsset {
        AVURLAsset(url: url, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
    }
}
