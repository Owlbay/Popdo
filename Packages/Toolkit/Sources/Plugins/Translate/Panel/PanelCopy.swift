import Contracts
import Foundation
import TranslateCommon

/// 译文一侧的一句话和它的按钮。
package struct PanelNotice: Equatable {
    package enum Lead: Equatable { case none, busy, failure, symbol(String) }
    package enum Button: Equatable {
        case changeService, download, send, cancel, editKey, retry(asks: Bool), pickPart, openFeature, useSystem, setUp, copy, translate, pickSource, pickTarget
        package var title: String {
            switch self {
            case .changeService: "换服务"
            case .download: "下载…"
            case .send: "发送…"
            case .cancel: "取消"
            case .editKey: "改密钥…"
            case .retry(let asks): asks ? "重试…" : "重试"
            case .pickPart: "选一段"
            case .openFeature: "去开启"
            case .useSystem: "用系统翻译"
            case .setUp: "服务设置…"
            case .copy: "复制"
            case .translate: "翻译"
            case .pickSource, .pickTarget: "选择语言"
            }
        }
        /// 点了弹语言菜单，带上下箭头。
        package var isPopup: Bool { self == .pickSource || self == .pickTarget }
        package var isPrimary: Bool { !isPopup && self != .cancel && self != .copy }
        /// 要跳到设置里去。
        var needsReveal: Bool { [.editKey, .openFeature, .setUp].contains(self) }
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
        case .running(.downloading(let language), partial: nil): PanelNotice(lead: .busy, text: "正在下载\(Languages.name(language))语言包", buttons: [])
        case .running(_, partial: nil): PanelNotice(lead: .busy, text: route.title, buttons: [.cancel])
        case .waiting(.pack(let language)): PanelNotice(lead: .symbol("arrow.down.to.line"), text: "缺\(Languages.name(language))语言包", buttons: [.changeService, .download])
        case .waiting(.confirm): PanelNotice(lead: .symbol(route.symbol), text: route.title, buttons: [.send])
        case .unfinished: PanelNotice(lead: .failure, text: "未完成", buttons: [.copy, retry], isAlarming: true)
        case .stale: PanelNotice(lead: .none, text: "原文已改", buttons: [.translate])
        case .outdated: PanelNotice(lead: .none, text: "图片改过了", buttons: [])
        case .failed(.systemOnly), .blocked(.systemOnly): PanelNotice(lead: .none, text: "已设为只用系统自带", buttons: canUseSystem ? [.useSystem] : [])
        case .failed(let failure): failed(failure, route.title, retry)
        case .blocked(.allOff): PanelNotice(lead: .none, text: "翻译方式全关了", buttons: [.openFeature])
        case .blocked(.noService(let engine)): PanelNotice(lead: .none, text: "\(engine)还没配好", buttons: [.setUp])
        case .blocked(.closed(let engine)): PanelNotice(lead: .none, text: "「\(engine)」未开启", buttons: [.changeService])
        case .blocked(.preferredMissing): PanelNotice(lead: .failure, text: "首选的翻译服务用不了", buttons: [.changeService])
        case .blocked(.gone(let service)): PanelNotice(lead: .failure, text: spaced(service, "用不了"), buttons: [.changeService])
        }
    }
    private static func failed(_ failure: TranslationFailure, _ name: String, _ retry: PanelNotice.Button) -> PanelNotice {
        func trouble(_ text: String, _ button: PanelNotice.Button) -> PanelNotice { PanelNotice(lead: .failure, text: text, buttons: [button]) }
        return switch failure {
        case .unknownLanguage: PanelNotice(lead: .none, text: "认不出语言", buttons: [.pickSource])
        case .sameLanguage(let language): PanelNotice(lead: .none, text: "原文已经是\(Languages.name(language))", buttons: [.pickTarget])
        case .unsupported(let language): trouble(spaced(name, "不支持\(Languages.name(language))"), .changeService)
        case .tooLong(let count, let limit, let unit): trouble("\(number(count)) / \(number(limit)) \(unit.name)", .pickPart)
        case .needsSetup: trouble(spaced(name, "还没配好"), .setUp)
        case .badKey: trouble(spaced(name, "不接受这个密钥"), .editKey)
        case .forbidden: trouble("账户没开通文本翻译", .changeService)
        case .rateLimited: trouble(spaced(name, "请求太频繁"), retry)
        case .quota(.monthly): trouble(spaced(name, "额度用完了"), .changeService)
        case .quota(.balance): trouble(spaced(name, "余额不足"), .changeService)
        case .offline: trouble("没有网络", retry)
        case .unreachable: trouble(spaced(name, "连不上"), .changeService)
        case .server(let code): trouble(spaced(name, "出错") + (code.map { "（\($0)）" } ?? ""), retry)
        case .timeout(billed: true): trouble("没收到结果，可能已计费", retry)
        case .timeout(billed: false), .interrupted: trouble("没收到完整结果，服务可能已处理过", retry)
        case .clockSkew: trouble("电脑时间不准，" + spaced(name, "没有接受"), retry)
        case .redirected: trouble(spaced(name, "把请求转到了别处，没有跟随"), .changeService)
        case .badReply: trouble("看不懂" + spaced(before: true, name, "的回复"), retry)
        case .refused(let text, let remedy): trouble(text, remedy == .setUp ? .setUp : .changeService)
        case .cancelled, .systemOnly, .engineClosed: trouble(spaced(name, "用不了"), .changeService)   // 前两个到不了这里；引擎一关就按「走不了」显示
        }
    }
    /// 名称两边遇到西文要空一格：「DeepL 出错」「系统翻译出错」。
    private static func spaced(before: Bool = false, _ name: String, _ text: String) -> String {
        (before && name.first?.isASCII == true ? " " : "") + name + (name.last?.isASCII == true ? " " : "") + text
    }
    private static func number(_ value: Int) -> String { value.formatted(.number.locale(Locale(identifier: "en_US"))) }

    /// 源语言按钮上的字。
    package static func source(_ from: LanguageID?, detected: LanguageID?) -> String {
        from.map(Languages.name) ?? detected.map { "\(Languages.name($0))（自动）" } ?? "自动检测"
    }
    /// 选区里的卡把两边并成一个按钮。
    package static func direction(_ from: LanguageID?, detected: LanguageID?, to: LanguageID) -> String {
        "\((from ?? detected).map(Languages.name) ?? "自动检测") → \(Languages.name(to))"
    }
    /// 复制、钉住没做成时的一句原因。
    static func reason(_ error: ActionError, or other: String) -> String {
        if case .failed(_, let message) = error { message } else { other }
    }
}
extension TranslationFailure.Unit {
    fileprivate var name: String { switch self { case .characters: "字符"; case .segments: "段"; case .kilobytes: "KB" } }
}
