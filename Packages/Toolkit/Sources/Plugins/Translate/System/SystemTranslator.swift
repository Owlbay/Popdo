import Contracts
import TranslateCommon

enum PackStatus: Sendable { case installed, needsDownload, unsupported }

/// 系统的翻译框架。引擎只跟它说话，测试因此不碰系统，也不会真的弹出下载框。
protocol SystemTranslator: Sendable {
    /// 地区变体已合并，如英语只有一项；中文分简体、繁体。
    func supported() async -> [LanguageID]
    /// 只查，不下载。
    func status(from: LanguageID, to: LanguageID) async -> PackStatus
    /// 没把握时是 nil，由用户自己选。
    func detect(_ text: String) async -> LanguageID?
    /// 返回的与 `segments` 逐段对应。`allowsDownload` 为真时可能出现系统的下载框；任务取消时当场返回。
    @MainActor func translate(_ segments: [String], from: LanguageID, to: LanguageID, allowsDownload: Bool,
                              on stage: any TranslationStage) async throws(TranslationFailure) -> [String]
}
extension SystemTranslator {
    /// 这一门装了没有。系统只答「一对」，所以拿首选语言来配；配不上（简体与繁体之间不能互译）就换英语。
    func status(of id: LanguageID, home: LanguageID) async -> PackStatus {
        let status = await status(from: id, to: home)
        return status == .unsupported ? await self.status(from: id, to: "en") : status
    }
}
