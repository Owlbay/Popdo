import Foundation
import Testing
import TranslateCommon
@testable import TranslatePanel

@Suite struct PanelCopyTests {
    private let system = RouteInfo(id: .system, title: "系统翻译", symbol: "display", isExternal: false)
    private let deepL = RouteInfo(id: TranslationRoute(engine: "translate.api", service: "x"), title: "DeepL", symbol: "server.rack", isExternal: true)
    private func words(_ failure: TranslationFailure, _ route: RouteInfo) -> String? { PanelCopy.notice(for: .failed(failure), route: route, canUseSystem: true)?.text }

    @Test("每种失败的文案与出路照画板", arguments: [
        (TranslationFailure.badKey, "DeepL 不接受这个密钥", PanelNotice.Button.editKey), (.forbidden, "账户没开通文本翻译", .changeService),
        (.rateLimited, "DeepL 请求太频繁", .retry(asks: true)), (.quota(.monthly), "DeepL 额度用完了", .changeService), (.quota(.balance), "DeepL 余额不足", .changeService),
        (.offline, "没有网络", .retry(asks: true)), (.server(503), "DeepL 出错（503）", .retry(asks: true)), (.server(nil), "DeepL 出错", .retry(asks: true)),
        (.timeout(billed: true), "没收到结果，可能已计费", .retry(asks: true)), (.timeout(billed: false), "没收到完整结果，服务可能已处理过", .retry(asks: true)),
        (.tooLong(count: 5312, limit: 5000, unit: .characters), "5,312 / 5,000 字符", .pickPart), (.tooLong(count: 52, limit: 50, unit: .segments), "52 / 50 段", .pickPart),
        (.tooLong(count: 140, limit: 128, unit: .kilobytes), "140 / 128 KB", .pickPart), (.unreachable, "DeepL 连不上", .changeService),
        (.clockSkew, "电脑时间不准，DeepL 没有接受", .retry(asks: true)), (.needsSetup, "DeepL 还没配好", .setUp),
        (.redirected, "DeepL 把请求转到了别处，没有跟随", .changeService), (.badReply, "看不懂 DeepL 的回复", .retry(asks: true)),
        (.unsupported("bo"), "DeepL 不支持藏语", .changeService), (.refused("密钥或区域不对", .setUp), "密钥或区域不对", .setUp), (.refused("内容被拦下了", .changeService), "内容被拦下了", .changeService),
    ]) func failures(_ failure: TranslationFailure, _ text: String, _ button: PanelNotice.Button) {
        #expect(PanelCopy.notice(for: .failed(failure), route: deepL, canUseSystem: true) == PanelNotice(lead: .failure, text: text, buttons: [button]))
    }
    @Test("有道的那一格英文叫 App Secret，报错与按钮也这么叫；中文不变") func appSecret() async {
        let youdao = RouteInfo(id: TranslationRoute(engine: "translate.api", service: "y"), title: "有道", symbol: "server.rack", isExternal: true, hasAppSecret: true)
        let notice = PanelCopy.notice(for: .failed(.badKey), route: youdao, canUseSystem: true)
        #expect(notice?.text == "有道不接受这个密钥" && notice?.buttons == [.editSecret] && notice?.buttons.first?.title == "改密钥…")
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            func said(_ title: String, _ hasAppSecret: Bool) -> [String?] {
                let route = RouteInfo(id: TranslationRoute(engine: "translate.api", service: "y"), title: title, symbol: "server.rack", isExternal: true, hasAppSecret: hasAppSecret)
                let notice = PanelCopy.notice(for: .failed(.badKey), route: route, canUseSystem: true)
                return [notice?.text, notice?.buttons.first?.title]
            }
            #expect(said("Youdao", true) == ["Youdao didn’t accept this app secret", "Change App Secret…"])
            #expect(said("DeepL", false) == ["DeepL didn’t accept this API key", "Change API Key…"])
        }
    }
    @Test("中文名称后面不空格") func spacing() {
        #expect(words(.unsupported("bo"), system) == "系统翻译不支持藏语")
        #expect(words(.badReply, system) == "看不懂系统翻译的回复")
        #expect(words(.unreachable, system) == "系统翻译连不上")
    }
    @Test("认不出语言、语言相同时给对应的语言菜单") func languages() {
        #expect(PanelCopy.notice(for: .failed(.unknownLanguage), route: system, canUseSystem: true) == PanelNotice(lead: .none, text: "认不出语言", buttons: [.pickSource]))
        #expect(PanelCopy.notice(for: .failed(.sameLanguage("zh-Hans")), route: system, canUseSystem: true) == PanelNotice(lead: .none, text: "原文已经是简体中文", buttons: [.pickTarget]))
        #expect(PanelCopy.source(nil, detected: nil) == "自动检测")
        #expect(PanelCopy.source(nil, detected: "en") == "英语（自动）")
        #expect(PanelCopy.source("ja", detected: "en") == "日语")
    }
    @Test("只用系统自带而系统翻译也关着时，不给点不了的按钮") func systemOnly() {
        #expect(PanelCopy.notice(for: .blocked(.systemOnly), route: deepL, canUseSystem: false)?.buttons == [])
    }
    @Test("来源改过时只写原因，没有按钮") func outdated() {
        #expect(PanelCopy.notice(for: .outdated, route: deepL, canUseSystem: true) == PanelNotice(lead: .none, text: "图片改过了", buttons: []))
    }
    @Test("本机路线重试不弹确认，按钮不带省略号") func retry() {
        #expect(PanelNotice.Button.retry(asks: false).title == "重试" && PanelNotice.Button.retry(asks: true).title == "重试…")
    }
}
