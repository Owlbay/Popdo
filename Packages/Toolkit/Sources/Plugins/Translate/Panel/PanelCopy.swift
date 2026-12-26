import Contracts
import Foundation
import TranslateCommon
import Words

/// 译文一侧的一句话和它的按钮。
package struct PanelNotice: Equatable {
    package enum Lead: Equatable { case none, busy, failure, symbol(String) }
    package enum Button: Equatable {
        case changeService, download, send, cancel, editKey, editSecret, retry(asks: Bool), pickPart, openFeature, useSystem, setUp, copy, translate, pickSource, pickTarget
        package var title: String {
            switch self {
            case .changeService: tr("换服务")
            case .download: tr("下载…")
            case .send: tr("发送…")
            case .cancel: tr("取消")
            case .editKey: tr("改密钥…")
            case .editSecret: tr(key: .init("secret.app.change", defaultValue: "改密钥…", comment: "有道的那一格叫 App Secret"))
            case .retry(let asks): asks ? tr("重试…") : tr("重试")
            case .pickPart: tr("选一段")
            case .openFeature: tr("去开启")
            case .useSystem: tr("用系统翻译")
            case .setUp: tr("服务设置…")
            case .copy: tr("复制")
            case .translate: tr("翻译")
            case .pickSource, .pickTarget: tr("选择语言")
            }
        }
        /// 点了弹语言菜单，带上下箭头。
        package var isPopup: Bool { self == .pickSource || self == .pickTarget }
        package var isPrimary: Bool { !isPopup && self != .cancel && self != .copy }
        /// 要跳到设置里去。
        var needsReveal: Bool { [.editKey, .editSecret, .openFeature, .setUp].contains(self) }
    }
    package var lead: Lead, text: String, buttons: [Button]
    /// 文字也用错误色，如「未完成」。
    package var isAlarming = false
}

/// 全部文案。
package enum PanelCopy {
    /// - Parameters:
    ///   - route: 路线的名称，如「系统翻译」「DeepL」。
    ///   - canUseSystem: 系统翻译开着。
    package static func notice(for phase: PanelPhase, route: RouteInfo, canUseSystem: Bool) -> PanelNotice? {
        let retry = PanelNotice.Button.retry(asks: route.isExternal)
        return switch phase {
        case .idle, .done, .running(_, partial: _?): nil
        case .running(.downloading(let language), partial: nil): PanelNotice(lead: .busy, text: tr("正在下载\(Languages.name(language))语言包"), buttons: [])
        case .running(_, partial: nil): PanelNotice(lead: .busy, text: route.title, buttons: [.cancel])
        case .waiting(.pack(let language)): PanelNotice(lead: .symbol("arrow.down.to.line"), text: tr("缺\(Languages.name(language))语言包"), buttons: [.changeService, .download])
        case .waiting(.confirm): PanelNotice(lead: .symbol(route.symbol), text: route.title, buttons: [.send])
        case .unfinished: PanelNotice(lead: .failure, text: tr("未完成"), buttons: [.copy, retry], isAlarming: true)
        case .stale: PanelNotice(lead: .none, text: tr("原文已改"), buttons: [.translate])
        case .outdated: .outdated
        case .failed(.systemOnly), .blocked(.systemOnly): PanelNotice(lead: .none, text: tr("已设为只用系统自带"), buttons: canUseSystem ? [.useSystem] : [])
        case .failed(let failure): failed(failure, route, retry)
        case .blocked(.allOff): PanelNotice(lead: .none, text: tr("翻译方式全关了"), buttons: [.openFeature])
        case .blocked(.noService(let engine)): PanelNotice(lead: .none, text: tr("\(engine)还没配好"), buttons: [.setUp])
        case .blocked(.closed(let engine)): PanelNotice(lead: .none, text: tr("「\(engine)」未开启"), buttons: [.changeService])
        case .blocked(.preferredMissing): PanelNotice(lead: .failure, text: tr("首选的翻译服务用不了"), buttons: [.changeService])
        case .blocked(.gone(let service)): PanelNotice(lead: .failure, text: tr("\(service.spaced)用不了"), buttons: [.changeService])
        }
    }
    private static var appSecret: String { tr(key: .init("secret.app", defaultValue: "密钥", comment: "放在句子里；有道的那一格叫 App Secret")) }
    private static func failed(_ failure: TranslationFailure, _ route: RouteInfo, _ retry: PanelNotice.Button) -> PanelNotice {
        let name = route.title
        func trouble(_ text: String, _ button: PanelNotice.Button) -> PanelNotice { PanelNotice(lead: .failure, text: text, buttons: [button]) }
        return switch failure {
        case .unknownLanguage: PanelNotice(lead: .none, text: tr("认不出语言"), buttons: [.pickSource])
        case .sameLanguage(let language): PanelNotice(lead: .none, text: tr("原文已经是\(Languages.name(language))"), buttons: [.pickTarget])
        case .unsupported(let language): trouble(tr("\(name.spaced)不支持\(Languages.name(language))"), .changeService)
        case .tooLong(let count, let limit, let unit): trouble(tooLong(number(count), number(limit), unit), .pickPart)
        case .needsSetup: trouble(tr("\(name.spaced)还没配好"), .setUp)
        case .badKey where route.hasAppSecret: trouble(tr("\(name.spaced)不接受这个\(appSecret)"), .editSecret)
        case .badKey: trouble(tr("\(name.spaced)不接受这个密钥"), .editKey)
        case .forbidden: trouble(tr("账户没开通文本翻译"), .changeService)
        case .rateLimited: trouble(tr("\(name.spaced)请求太频繁"), retry)
        case .quota(.monthly): trouble(tr("\(name.spaced)额度用完了"), .changeService)
        case .quota(.balance): trouble(tr("\(name.spaced)余额不足"), .changeService)
        case .offline: trouble(tr("没有网络"), retry)
        case .unreachable: trouble(tr("\(name.spaced)连不上"), .changeService)
        case .server(let code?): trouble(tr("\(name.spaced)出错（\(String(code))）"), retry)
        case .server(nil): trouble(tr("\(name.spaced)出错"), retry)
        case .timeout(billed: true): trouble(tr("没收到结果，可能已计费"), retry)
        case .timeout(billed: false), .interrupted: trouble(tr("没收到完整结果，服务可能已处理过"), retry)
        case .clockSkew: trouble(tr("电脑时间不准，\(name.spaced)没有接受"), retry)
        case .redirected: trouble(tr("\(name.spaced)把请求转到了别处，没有跟随"), .changeService)
        case .badReply: trouble(tr("看不懂\(name.spacedInside)的回复"), retry)
        case .refused(let text, let remedy): trouble(text, remedy == .setUp ? .setUp : .changeService)
        case .cancelled, .systemOnly, .engineClosed: trouble(tr("\(name.spaced)用不了"), .changeService)   // 前两个到不了这里；引擎一关就按「走不了」显示
        }
    }
    private static func tooLong(_ count: String, _ limit: String, _ unit: TranslationFailure.Unit) -> String {
        switch unit {
        case .characters: tr("\(count) / \(limit) 字符")
        case .segments: tr("\(count) / \(limit) 段")
        case .kilobytes: tr("\(count) / \(limit) KB")
        }
    }
    private static func number(_ value: Int) -> String { value.formatted(.number.locale(Words.locale)) }

    /// 源语言按钮上的字。
    package static func source(_ from: LanguageID?, detected: LanguageID?) -> String {
        from.map(Languages.name) ?? detected.map { tr("\(Languages.name($0))（自动）") } ?? tr("自动检测")
    }
    /// 选区里的卡把两边并成一个按钮。
    package static func direction(_ from: LanguageID?, detected: LanguageID?, to: LanguageID) -> String {
        "\((from ?? detected).map(Languages.name) ?? tr("自动检测")) → \(Languages.name(to))"
    }
    /// 复制、钉住没做成时的一句原因。
    static func reason(_ error: ActionError, or other: String) -> String {
        if case .failed(_, let message) = error { message } else { other }
    }
}
extension PanelNotice {
    /// 选区里还没有译文卡时的几句。
    static var reading: PanelNotice { PanelNotice(lead: .busy, text: tr("识别中"), buttons: [.cancel]) }
    static var noText: PanelNotice { PanelNotice(lead: .none, text: tr("没有文字"), buttons: [.cancel]) }
    static var moved: PanelNotice { PanelNotice(lead: .none, text: tr("图片改过了"), buttons: [.cancel, .translate]) }
    /// 窗口里的同一句，没有按钮。
    fileprivate static var outdated: PanelNotice { PanelNotice(lead: .none, text: tr("图片改过了"), buttons: []) }
}
extension String {
    /// 放在中文前的名字。中文与西文之间空一格：「DeepL 出错」「系统翻译出错」；别的语言由句子自己空。
    fileprivate var spaced: String { Words.language == .zhHans && last?.isASCII == true ? self + " " : self }
    /// 两边都是中文的。
    fileprivate var spacedInside: String { (Words.language == .zhHans && first?.isASCII == true ? " " : "") + spaced }
}
