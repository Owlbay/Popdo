import AppKit
import AppWords
@testable import ClipboardHistory
import CommandRouting
import Contracts
import ExternalRequests
import Hotkeys
import PluginRuntime
@_spi(Appearance) import Look
@testable import Popdo
import Providers
@testable import RequestReview
import SpeechExternal
import SystemKeys
import SwiftUI
import Testing
import TranslateCommon

/// 只出图、列文字的走法，由 `scripts/languages/shots.sh` 用环境变量打开；「各主题出图」的 `check` 也走它。没打开时 `current` 是 nil，一切照旧。
/// 包测试里有同样的一份（`Sources/TestSupport/Offscreen.swift`），存出来的两种文件要一样，脚本一起读。
struct Gallery: Sendable {
    static let current = Gallery(ProcessInfo.processInfo.environment)
    /// 拉长版要有清单才判得了对错；没有就整套跳过，免得看着像通过了。只设了语言、没打开出图的也算没有。
    static var canJudge: Bool { canJudge(isLong: Words.isLong, current) }
    static func canJudge(isLong: Bool, _ gallery: Gallery?) -> Bool { !isLong || gallery?.unmoved != nil }

    let folder: URL, theme: Theme, look: NSAppearance.Name
    /// 只要这个界面和名字以「它-」开头的，nil 是全部。
    let only: String?
    /// 还没搬的目录，nil 是没有传。
    let unmoved: [String]?
    init?(_ environment: [String: String]) {
        guard let path = environment["POPDO_SHOTS"], let theme = Theme.all.first(where: { $0.id == environment["POPDO_THEME"] }) else { return nil }
        folder = URL(filePath: path); self.theme = theme
        look = environment["POPDO_LOOK"] == "dark" ? .darkAqua : .aqua
        only = environment["POPDO_SCREEN"]; unmoved = environment["POPDO_UNMOVED"]?.split(separator: ":").map(String.init)
    }
    func wants(_ name: String) -> Bool { only.map { name == $0 || name.hasPrefix("\($0)-") } ?? true }

    /// 存一张图、一份文字；拉长版里漏了的，这个界面的目录都搬完了才算失败。
    @MainActor func keep(_ name: String, _ window: NSWindow, _ image: CGImage) {
        guard let screen = Screen.of(name) else { Issue.record("「\(name)」没有写明字来自哪几个目录，加进 `Screen.all`"); return }
        let stage = Offstage(window), words = stage.words, leaks = Words.isLong ? Self.leaks(in: stage.ownWords, except: screen.made) : []
        do {
            // 垫上窗口的底：提示窗的底是系统另外画的，不垫就是透明的。
            let whole = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: image.width, pixelsHigh: image.height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!, area = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            let context = NSGraphicsContext(bitmapImageRep: whole)!
            NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = context
            window.effectiveAppearance.performAsCurrentDrawingAppearance { NSColor.windowBackgroundColor.setFill(); area.fill() }
            context.cgContext.draw(image, in: area)
            try whole.representation(using: .png, properties: [:])!.write(to: folder.appending(path: "\(name).png"))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(["words": words, "leaks": leaks, "sources": screen.sources]).write(to: folder.appending(path: "\(name).json"))
        } catch { Issue.record(error, "\(name)") }
        if leaks != [], !Self.isWaiting(screen.sources, unmoved ?? []) { Issue.record("「\(name)」有没取字的：\(leaks.joined(separator: " ／ "))") }
    }
    /// 这几个目录里还有没搬的。
    static func isWaiting(_ sources: [String], _ unmoved: [String]) -> Bool { sources.contains { source in unmoved.contains { source == $0 || source.hasPrefix("\($0)/") } } }
    /// 一组界面文字里漏了的。说得出来源的几种不算：整条就是一个组合键的读法，和被换行分成两段的一句。
    @MainActor static func leaks(in words: [String], except made: [String]) -> [String] {
        let halves = halves(of: words)
        return words.filter { !combos.contains($0) && !halves.contains($0) && isLeak($0, except: made) }
    }
    /// 带修饰键的组合键念什么，由产品自己的 `spokenText` 算出来。修饰键两种语言都念英文，不取字；键名要取，写死的（「Command 回车」）对不上。
    @MainActor private static let combos: Set<String> = Set((UInt16(0)..<128).flatMap { code in (1..<16).map { KeyCombo(code, .init(rawValue: $0)).spokenText } })
    /// 搜索面板把一句话在换行处分成标题与小字，拉长版的两个方括号就各在一段。拼回去正好是「［同一句同一句］」的才算取过字。
    static func halves(of words: [String]) -> Set<String> {
        var found: Set<String> = []
        for title in words where title.hasPrefix("［") {
            for detail in words where detail.hasSuffix("］") {
                let whole = "\(title)\n\(detail)".dropFirst().dropLast(), half = whole.prefix(whole.count / 2)
                if whole == half + half { found.formUnion([title, detail]) }
            }
        }
        return found
    }
    /// 去掉方括号里的和测试自己造的，还剩字的就是漏了。数字、标点、按键符号不算字。
    static func isLeak(_ text: String, except made: [String]) -> Bool {
        var rest = text
        while let part = rest.firstMatch(of: /［[^［］]*］/) { rest.removeSubrange(part.range) }   // 句子套着句子时从里往外去
        rest.replace(/PopdoTests-[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}/, with: "")   // `temporaryFolder()` 的名字，每次不同，写不进清单
        for one in made.sorted(by: { $0.count > $1.count }) { rest = rest.replacingOccurrences(of: one, with: "") }
        return rest.contains(where: \.isLetter)
    }
}

/// 一个界面的字来自哪几个目录（写法与 `unmoved.txt` 的行相同），和测试自己造的字：文件名、应用名、网址、键帽。
/// 名字查不到就从后面去掉一段再查，如「设置-general」用「设置」的。
struct Screen {
    let sources: [String], made: [String]
    init(_ sources: [String], made: [String] = []) { self.sources = sources; self.made = made }
    static func of(_ name: String) -> Screen? {
        var name = name[...]
        while true {
            if let screen = all[String(name)] { return screen }
            guard let cut = name.lastIndex(of: "-") else { return nil }
            name = name[..<cut]
        }
    }
    private static let sources = "Packages/Toolkit/Sources", plugins = "\(sources)/Plugins"
    private static let look = "\(sources)/Shared/Look", contracts = "\(sources)/Core/Contracts", providers = "\(sources)/Services/Providers", requests = "\(sources)/Services/ExternalRequests", shortcuts = "App/ShortcutSettings"
    private static let host = "App/Shell/HostComponent.swift", panel = ["App/Shell/Search", "\(sources)/Shared/Look/SearchParts.swift"]
    private static func plugin(_ paths: String...) -> [String] { paths.map { "\(plugins)/\($0)" } }
    private static let capture = plugin("Capture/Shot", "Capture/Editor", "Capture/Pin", "Capture/Scroll"), record = plugin("Record/Common", "Record/Video", "Record/GIF")
    private static let speech = plugin("Speech/Common", "Speech/Dictation", "Speech/Insert", "Speech/External"), engines = [providers] + plugin("OCR", "Translate") + speech
    /// 设置窗的侧栏在每一页上都有。「显示菜单」是系统给「更多」按钮的。
    private static func settings(_ sources: [String], made: [String] = []) -> Screen { Screen(["App/Settings", "App/Composition"] + sources, made: ["架子", "显示菜单"] + made) }
    private static func feature(_ sources: [String], made: [String] = []) -> Screen { settings([shortcuts, look] + sources, made: made) }
    private static func alert(_ sources: [String], made: [String] = []) -> Screen { Screen(["App/PluginCenter"] + sources, made: made) }
    private static let film = ["Record Screen", "Record GIF"]
    /// 产品名、测试里的服务名与地址。
    private static let vendors = ["DeepL", "LibreTranslate", "PaddleOCR", "whisper.cpp", "看图", "视觉模型", "https://vision.example.invalid/v1", "vision.example.invalid", "demo-vision-7b", "demo-vision-mini", "demo-text-3b",
                                  "http://ocr.example.invalid/ocr", "openapi.youdao.com", "api.cognitive.microsofttranslator.com", "api-free.deepl.com"]
    private static let keys = ["Control Command S", "Control Command J", "Command N"], drop = ["登录报错.png", "演示.mov", "MB"]

    /// 「搜索插件」那几张里测试造的文件，和它们的大小与日期：文件写死是 2025 年 12 月 20 日、6 字节，文件夹是当天建的。日期与大小用产品的写法算出来，不写成通配。
    private static func found(_ more: String...) -> Screen {
        let day = DateComponents(calendar: .current, year: 2025, month: 12, day: 20, hour: 12).date!
        return Screen(panel + plugin("Search"), made: ["Q4 Report.pdf", "Q4.md", "Q4", "Budget.xlsx", "notes.txt", "Contracts", "Archive", "Empty", "Nothing", "node_modules", "Ledger", "Meter", "zzzz", "zzz", "PDF", "MB",
                                                       Words.date(day, .dateTime.year().month().day()), Words.date(.now, .dateTime.month().day()), Words.size(6)] + more)
    }
    private static let states = ["App/Settings", "App/Onboarding", "App/Appearance", "App/Composition", "App/FavoriteCommands", "App/Shell", shortcuts, contracts] + capture + record + speech + plugin("Clipboard", "OCR", "Translate", "Search", "Shortcuts/Map", "Windows/Layout")

    static let all: [String: Screen] = {
        let general = settings(["App/Appearance", "App/FavoriteCommands", look, host] + plugin("Capture/Shot", "OCR", "Translate"), made: ["没有这个词"])
        var pages: [String: Screen] = [
            "设置-general": general, "设置-查不到": general, "设置-筛选": general,
            "设置-hotkeys": settings([shortcuts, "App/Shell", host] + capture + record + speech + plugin("Clipboard", "OCR", "Translate", "Shortcuts/Map", "Windows/Layout"), made: ["显示"]),
            "设置-permissions": settings([contracts, "App/Shell"] + capture + record + speech + plugin("OCR", "Translate", "Shortcuts/Map", "Windows/Layout")),
            "设置-running": settings(["App/ActivityInspector"]), "设置-services": settings(["App/ProviderSettings"] + engines, made: ["Mac"]),
            "设置-about": settings(["App/Settings/About", "Packages/Toolkit/Sources/Services/Updates"], made: ["Popdo"]),
            "设置-capture": feature(capture), "设置-clipboard": feature(plugin("Clipboard")), "设置-ocr": feature([providers] + plugin("OCR")), "设置-translate": feature([providers] + plugin("Translate")),
            "设置-record": feature(["\(sources)/Services/LiveCapture"] + record), "设置-search": feature(panel + plugin("Search"), made: [".git", "node_modules", ".build"]),
            "设置-shortcuts": feature(plugin("Shortcuts/Map")), "设置-speech": feature(["\(sources)/Services/MicrophoneAccess", providers] + speech),
            "设置-theme": feature([], made: ["显示", "3 张贴图", "2 张隐藏", "记录"]), "设置-windows": feature(plugin("Windows/Layout")),
        ]
        for (name, screen) in pages { pages[name.replacingOccurrences(of: "设置-", with: "设置整页-")] = screen }
        return pages.merging([
            "功能总页": Screen(["App/Settings", "App/Composition"], made: ["架子"]), "选择功能": Screen(["App/Settings"] + plugin("Search")), "选中的行": Screen([look], made: ["区域截图", "没有生效"]),
            "设置状态-总页": Screen(states, made: ["架子", "state/架子", "state/state.stuck", "state.stuck", "state.show", "state.fail", "state.draw"]),   // 重复登记的那几行写编号
            "设置状态": Screen(states,
                               made: ["简体中文", "English", "架子", "图板", "显示", "登录报错.png", "贴图 2", "编辑中", "截图", "Popdo", "测试用途", "取字", "磁盘没有连接", "显示菜单"] + keys),
            "快捷键": Screen([shortcuts, "App/Shell", host] + capture, made: ["架子", "显示", "没有这个词"]),
            "恢复默认": Screen([shortcuts], made: ["区域截图", "窗口截图", "全屏截图", "钉住", "「搜索」在用", "系统在用"] + keys),
            "应用预设": Screen([shortcuts], made: ["区域截图", "窗口截图", "全屏截图", "钉住", "「搜索」在用", "系统在用"] + keys),
            "快捷键状态": Screen([shortcuts, contracts, "App/Shell", host] + capture + record + speech + plugin("Clipboard", "OCR", "Translate", "Shortcuts/Map", "Windows/Layout"), made: ["gone.action"] + keys),
            "录入中": Screen([shortcuts]), "常用键": Screen([shortcuts], made: ["Command R"] + keys), "没录成": Screen([shortcuts], made: ["「搜索」在用"] + keys),
            "首次打开": Screen(["App/Settings", "App/Onboarding", "App/Composition", shortcuts] + capture, made: ["Popdo", "架子", "显示", "搜索"] + keys),
            "服务页": Screen(["App/ProviderSettings"] + engines, made: ["Mac", "DeepL", "api-free.deepl.com", "视觉模型", "vision.example.invalid"]),
            "选类型": Screen(["App/ProviderSettings", providers], made: ["DeepL", "PaddleOCR", "whisper.cpp"]),
            "服务表单": Screen(["App/ProviderSettings", providers, requests], made: vendors + ["Free", "Pro", "demo-app", "http://127.0.0.1:8080"]),
            "服务页-各状态": Screen(["App/ProviderSettings", providers, requests], made: vendors + ["Mac", "服务器机架"]), "服务页-只用系统自带": Screen(["App/ProviderSettings", providers, requests], made: vendors + ["Mac", "服务器机架"]),
            "确认框": Screen([requests, "\(sources)/Shared/RequestReview", providers, "\(plugins)/Speech/External"],
                          made: vendors + ["api-free.deepl.com", "Hello, world.", "译成简体中文，保留代码和数字，只输出译文", "识别图中全部文字，只输出文字", "KB", "transcribe-1", "asr.example.invalid", "云端转写", "中文"]),
            "提示窗-没通过测试": alert(["App/ProviderSettings", requests], made: ["DeepL"]), "提示窗-密钥没删掉": alert(["App/ProviderSettings", providers]),
            "占用空间": Screen(["App/ActivityInspector"], made: ["架子", "KB"]), "没有任务": Screen(["App/ActivityInspector"]),
            "正在运行": Screen(["App/ActivityInspector"], made: ["架子", "显示", "3 张贴图", "2 张隐藏"]),
            "正在运行-各状态": Screen(["App/ActivityInspector", "\(sources)/Core/ActivityLedger", contracts], made: ["架子", "记录", "目录", "监听", "登录报错.png"]),
            "正在运行-停不下来": Screen(["App/ActivityInspector", "\(sources)/Core/ActivityLedger", "\(sources)/Core/PluginRuntime", contracts], made: ["架子", "记录", "目录", "监听", "显示", "Clipboard History"]),
            "逐项处理": Screen(["App/Settings", "App/Shell"] + plugin("Capture/Pin"), made: ["登录报错.png", "贴图 2", "贴图 3", "贴图 4", "编辑中", "截图"]),
            "搜索": Screen(panel, made: ["a", "b", "报价单.pdf", "~/文稿", "文件", "昨天", "正文", "标题2", "打开", "在访达中显示", "拷贝路径", "去开启", "磁盘没有连接", "没有这个词"] + ["Drive", "Ledger", "Meter", "Q4", "Q5", "Contracts", "Archive", "PDF", "pdf", "Report", "Open", "With", "Show", "Move", "Rename", "zzzz", "example.com", "Command"]),
            "搜索-命令": Screen(panel + ["App/FavoriteCommands", host, contracts] + capture, made: ["Popdo", "架子", "显示", "钉住"]),
            "常用项": Screen(["App/FavoriteCommands", look, host] + capture + record + plugin("Clipboard", "OCR", "Translate"), made: ["架子", "显示"]),
            // 「led」是打进去的字，「/ 应用」是测试的应用文件夹。
            "搜索插件": found(), "搜索插件-动作-文件夹": found(), "搜索插件-应用": found("/ 应用"), "搜索插件-动作-应用": found("/ 应用", "led"),
            // 「警告」「简介」是系统给图标的名字。
            "提示": Screen(["App/Shell"], made: ["已在后台继续", "可以接着用别的", "报价单.pdf", "~/文稿", "警告", "简介"]),
            "提示窗-保存一项": alert([], made: ["登录报错.png"]), "提示窗-退出前保存": alert(["App/Settings"] + plugin("Capture/Pin")),
            "提示窗-清除数据": alert(plugin("Clipboard"), made: ["MB"]), "提示窗-剪贴板": Screen(plugin("Clipboard")), "提示窗-重置设置": alert(plugin("Clipboard")),
            "提示窗-失败": alert(["App/Shell"] + plugin("Capture/Pin", "Record/Video")), "提示窗-失败-没有权限": alert(["App/Shell", contracts]),
            "提示窗-允许": Screen(["App/Shell", contracts], made: ["测试用途", "Popdo"]), "提示窗-占着": alert(["App/Shell", host], made: film),
            "提示窗-重置宿主": alert(["App/Composition"]), "提示窗-没有重新打开": alert(["App/Shell"]), "提示窗-没停干净": alert([], made: ["Clipboard History", "记录", "KB"]),
            "提示窗-失败-要先开启": alert(["App/Shell"] + plugin("OCR")), "提示窗-失败-先结束": alert(["App/Shell"], made: film), "提示窗-失败-不能执行": alert(["App/Shell"]),
            "提示窗-失败-内容变了": alert(["App/Shell"]), "提示窗-失败-缺能力": alert(["App/Shell"]), "提示窗-重置设置-没有历史": alert([], made: film),
            "菜单": Screen(["App/Shell", host, "App/Composition"] + capture + record + speech + plugin("Clipboard", "OCR", "Translate", "Search", "Shortcuts/Map", "Windows/Layout"), made: film + ["3 张贴图", "2 张隐藏", "架子", "显示", "报价单.pdf", "Popdo"]),
            "菜单-主菜单": Screen(["App/Shell/MainMenu.swift"], made: ["Popdo", "q", "z", "Z", "x", "c", "v", "a", "w"]),
            "提示窗-只用系统自带": Screen(["\(sources)/Shared/RequestReview"]),
            "译文出处": Screen(plugin("Translate"), made: ["Login failed: incorrect password", "登录失败：密码不正确", "Google Translate", "谷歌翻译"] + ["en", "zh-Hans"].map(Languages.name)),   // 语言名是系统给的
            "提示窗-删除服务": alert(["App/ProviderSettings"], made: ["DeepL"]), "提示窗-密钥无效": alert(["App/ProviderSettings"], made: ["DeepL"]),
            "交入": Screen(["App/ContentIntake"] + panel + plugin("Capture/Editor", "Capture/Pin", "OCR", "Record/GIF"), made: drop + ["Drive", "Q4 Report.pdf", "Contracts"]), "交入-别的文件-没做成": Screen(["App/ContentIntake", "App/Shell"] + panel, made: ["Drive", "Q4 Report.pdf", "MB"]),
        ]) { $1 }
    }()
}

/// 后台的事与没保存的东西各一样：「正在运行」页里由账本给字的那几种状态。
@MainActor private final class Busy: Component {
    nonisolated static let manifest = ComponentManifest(id: "theme.busy", title: "监听", enabledByDefault: true, actions: [
        ActionDescriptor(id: "busy.toggle", title: "记录", entries: [.settings], isToggle: true),
        ActionDescriptor(id: "busy.pause", title: "目录", entries: [.settings]),
    ])
    init(context: ComponentContext) throws(ActionError) {}
    var activities: [Activity] {
        [Activity(id: "a", title: "监听", symbol: "ear", state: .listening, control: "busy.pause"),
         Activity(id: "b", title: "记录", symbol: "doc", state: .listening, control: "busy.toggle"),
         Activity(id: "c", title: "目录", symbol: "folder", state: .paused, control: "busy.pause"),
         Activity(id: "d", title: "记录", symbol: "doc", state: .deferred(.thermal)),
         Activity(id: "e", title: "目录", symbol: "folder", state: .deferred(.disk))]
    }
    var unsaved: [UnsavedItem] { [UnsavedItem(id: ContentSource().current, title: "登录报错.png", save: {})] }
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

/// 四种会话各停在账本给字的一步上：还没报告、收尾、暂停中、可以结束。
@MainActor private final class Takes: Component {
    nonisolated static let manifest = ComponentManifest(id: "theme.takes", title: "监听", enabledByDefault: true, actions: [
        ActionDescriptor(id: "takes.wait", title: "监听", controls: [.finish]), ActionDescriptor(id: "takes.end", title: "记录", controls: [.finish]),
        ActionDescriptor(id: "takes.pause", title: "目录", controls: [.pause, .resume]), ActionDescriptor(id: "takes.stop", title: "监听", controls: [.finish]),
    ])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        switch call.action {
        case "takes.end": call.report(SessionStatus("", clock: SessionClock(elapsed: .seconds(12))))
        case "takes.pause": call.report(SessionStatus("目录", paused: true, clock: SessionClock(elapsed: .seconds(12))))
        case "takes.stop": call.report(SessionStatus("", clock: SessionClock(elapsed: .seconds(83), runningSince: .now)))
        default: break
        }
        try? await Task.sleep(for: .seconds(60))
        return .empty
    }
    func shutdown() async throws(ActionError) {}
}

/// 收尾后还占着两样东西：停用失败的那一行。占用名取账本里会有的两种，组件名用最长的英文功能名。
@MainActor private final class Jam: Component {
    nonisolated static let manifest = ComponentManifest(id: "theme.jam", title: "Clipboard History", enabledByDefault: true,
                                                        actions: [ActionDescriptor(id: "jam.show", title: "显示")], optional: [Capability<any Workload>.workload.id], storedData: ["记录"])
    private let owner: Owner, workload: any Workload
    private var kept: [Any] = []
    init(context: ComponentContext) throws(ActionError) { owner = context.owner; workload = try context.service(.workload) }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        let job = try workload.begin("jam", .foreground)
        if let hold = try job.offer(.textRecognition, bytes: 1) { kept.append(hold) }
        job.finish()
        kept.append(try ImageRef(width: 64, height: 64, scale: 1, owner: owner) { _ in })
        return .empty
    }
    func shutdown() async throws(ActionError) {}
}

/// 收尾迟迟不返回：「正在停止」那一行。
@MainActor private final class Hang: Component {
    nonisolated static let manifest = ComponentManifest(id: "theme.hang", title: "记录", enabledByDefault: true, actions: [ActionDescriptor(id: "hang.show", title: "显示")])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) { try? await Task.sleep(for: .seconds(30)) }
}

/// 停不下来、动作会失败的组件。
@MainActor private final class Stuck: Component {
    nonisolated static let manifest = ComponentManifest(id: "state.stuck", title: "架子", enabledByDefault: true,
                                                        actions: [ActionDescriptor(id: "state.show", title: "显示"), ActionDescriptor(id: "state.fail", title: "取字"), ActionDescriptor(id: "state.draw", title: "显示", requires: ["state.drawing"])],
                                                        optional: [Capability.preferences.id, "state.drawing"], storedData: ["记录"])
    private let context: ComponentContext
    private var hold: Hold?
    init(context: ComponentContext) throws(ActionError) { self.context = context }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        if call.action == "state.fail" { throw .failed(.file, "磁盘没有连接") }
        hold = context.owner.ledger.hold(label: "图板", for: context.owner)
        return .empty
    }
    func shutdown() async throws(ActionError) {}
}
@MainActor private final class Board: Component {
    nonisolated static let manifest = ComponentManifest(id: "state.board", title: "图板", enabledByDefault: false, actions: [], provides: ["state.drawing"])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content { .empty }
    func shutdown() async throws(ActionError) {}
}

/// 菜单与占席位的提示窗要的：几种会话、留着的东西，和一个被占着就做不了的动作。名称用英文，看带名称的句子在英文里成不成句。
@MainActor private final class Film: Component {
    /// 正在进行时叫什么按编号查，所以英文图借用正式的编号（正式的那个组件让位，见 `launch`），句子才与产品一样。中文图照旧，好与留底比。
    nonisolated static let id: ComponentID = Words.language == .en ? "record.video" : "theme.film", take: ActionID = Words.language == .en ? "record.video.start" : "film.record"
    nonisolated static let manifest = ComponentManifest(id: id, title: "Record Screen", enabledByDefault: true, actions: [
        ActionDescriptor(id: take, title: "Record Screen", symbol: "record.circle", controls: [.pause, .resume, .finish, .reveal]),
        ActionDescriptor(id: "film.gif", title: "Record GIF…", symbol: "photo.stack", controls: [.finish]),
        ActionDescriptor(id: "film.show", title: "3 张贴图", symbol: "pin", entries: [.menu]),
    ])
    static var status: SessionStatus?, isPreparing = false
    init(context: ComponentContext) throws(ActionError) {}
    var holdings: [Holding] { [Holding(title: "3 张贴图", symbol: "pin", count: 0, action: "film.show", detail: "2 张隐藏")] }
    func canReveal(_ session: InvocationID) -> Bool { Self.isPreparing }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        if let status = Self.status { call.report(status) }
        try? await Task.sleep(for: .seconds(60))
        return .empty
    }
    func shutdown() async throws(ActionError) {}
}

/// 「各主题出图」里没有的界面，与查漏的规则。画图的几条只在用 `shots.sh` 时跑。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canJudge, "拉长版要传还没搬的目录")) final class 各语言出图 {
    let stage = 各主题出图()
    nonisolated static let drawing: ConditionTrait = .enabled(if: Gallery.current != nil, "用 shots.sh 出图时才跑")

    @Test(arguments: [("［截图截图］", false), ("［截图截图］、［录屏录屏］", false), ("［共 ［两项两项］ 共 ［两项两项］］", false), ("［保存保存］ ⌘⌫ 40%", false), ("报价单.pdf ［打开打开］", false),
                      ("截图", true), ("［截图截图］，已选", true), ("Hello", true), ("报价单.pdf 的副本", true)])
    func 没有方括号的就是漏了(_ text: String, _ isLeak: Bool) { #expect(Gallery.isLeak(text, except: ["报价单.pdf"]) == isLeak) }
    /// 界面上写着这几条，其余都有来源。
    @Test(arguments: [
        (["Command O", "Control Command 2", "Command F5"], []), (["Command Palette", "Option", "Tab"], ["Command Palette", "Option", "Tab"]),
        (["按 Command O", "Command O 打开"], ["按 Command O", "Command O 打开"]),
        (["［标题", "小字标题\n小字］"], []), (["［标题", "小字"], ["［标题", "小字"]), (["［标题", "写死标题\n小字］"], ["［标题", "写死标题\n小字］"]), (["标题", "小字"], ["标题", "小字"]),
        (["PopdoTests-16A8A9E1-3AB5-49F9-96BA-08BC23FA6864 / 甲.txt"], []), (["PopdoTests", "PopdoTests-16A8A9E1-3AB5-49F9-96BA-08BC23FA6864 / 应用"], ["PopdoTests", "PopdoTests-16A8A9E1-3AB5-49F9-96BA-08BC23FA6864 / 应用"]),
    ] as [([String], [String])]) func 说得出来源的才放行(_ words: [String], _ leaks: [String]) { #expect(Gallery.leaks(in: words, except: ["甲.txt"]) == leaks) }
    /// 只有拉长版判漏，那时键名念「［回车回车］」。
    @Test(.enabled(if: Words.isLong, "只在拉长版里判")) func 组合键里写死的键名抓得住() {
        #expect(Gallery.leaks(in: ["Command 回车", "Command Return", "Command \(tr("回车"))"], except: []) == ["Command 回车", "Command Return"])
    }
    @Test(.enabled(if: Words.language == .zhHans, "拉长版按中文写日期")) func 搜索插件里写死的日期与大小照样抓得住() throws {
        func left(_ text: String, on name: String) throws -> Bool { try Gallery.leaks(in: [text], except: #require(Screen.of(name)).made) != [] }
        #expect(try !left("［修改修改］ 2025年12月20日，［大小大小］ 6字节", on: "搜索插件-文件"))
        for text in ["2025年12月21日", "昨天", "修改 2025年12月20日", "7字节", "6 bytes", "Dec 20, 2025", "Tab", "led", "来源 应用"] { #expect(try left(text, on: "搜索插件-文件"), "\(text)") }
        #expect(try left("应用", on: "搜索插件-应用") && !left("Contracts / 应用", on: "搜索插件-应用"))
        #expect(try left("state.other", on: "设置状态-总页") && left("state.stuck", on: "设置状态-功能页"))
    }
    /// 系统的两个按钮不算；同一个字写死在别处、或给系统的按钮另起了名字，都还在。
    @Test func 系统查找框自带的按钮不算漏() throws {
        func words(_ change: (NSSearchField) -> Void = { _ in }, beside text: String? = nil) -> [String] {
            let field = NSSearchField(frame: CGRect(x: 0, y: 0, width: 200, height: 28)), room = NSView(frame: CGRect(x: 0, y: 0, width: 200, height: 80))
            field.stringValue = "1"; change(field); room.addSubview(field)
            if let text { let label = NSTextField(labelWithString: text); label.frame = CGRect(x: 0, y: 40, width: 200, height: 20); room.addSubview(label) }
            return Offstage(UnseenWindow(room, size: room.frame.size)).ownWords
        }
        let cell = try #require(NSSearchField().cell as? NSSearchFieldCell), names = [cell.searchButtonCell, cell.cancelButtonCell].compactMap { $0?.accessibilityLabel() }
        #expect(names.count == 2 && names.allSatisfy { !$0.isEmpty })
        #expect(!words().contains(where: names.contains))
        for name in names { #expect(words(beside: name).contains(name)) }
        let renamed = words { ($0.cell as? NSSearchFieldCell)?.searchButtonCell?.setAccessibilityLabel("写死的") }
        #expect(renamed.contains("写死的"))
    }
    @Test func 拉长版没有清单就整套跳过() {
        let shots = ["POPDO_SHOTS": "/", "POPDO_THEME": "default"], listed = shots.merging(["POPDO_UNMOVED": "App/Settings"]) { $1 }
        #expect(!Gallery.canJudge(isLong: true, nil) && !Gallery.canJudge(isLong: true, Gallery(shots)) && Gallery.canJudge(isLong: true, Gallery(listed)))
        #expect(Gallery.canJudge(isLong: false, nil) && Gallery.canJudge(isLong: false, Gallery(shots)))
    }
    @Test func 有一个目录没搬就还不判() {
        let list = ["App/Settings", "App/Shell/Search"]
        #expect(Gallery.isWaiting(["App/Shell", "App/Settings/General"], list) && Gallery.isWaiting(["App/Settings"], list))
        // 上级搬完了，只剩单列的那几个：引用上级的不再等它们。
        #expect(!Gallery.isWaiting(["App/Shell", "App/SettingsReveal"], list) && !Gallery.isWaiting([], list))
    }
    /// 「used for」写在句子里；写进那四个词的话，别的键会读成病句。一个进程换不了语言，所以直接读应用包里的英文表。
    @Test func 常用键的提醒在英文里成句() throws {
        let words = try #require(Bundle.main.url(forResource: "Toolkit_AppWords", withExtension: "bundle").flatMap(Bundle.init(url:)))
        let english = try #require(words.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        func en(_ key: String) -> String { english.localizedString(forKey: key, value: nil, table: nil) }
        let uses = ["新建", "打印", "新建标签页", "刷新"].map(en)
        #expect(uses == ["New", "Print", "New Tab", "Refresh"])
        for use in uses {
            #expect(String(format: en("%@ 常用来%@"), "⌘R", use) == "⌘R is often used for \(use)")
            #expect(String(format: en("已设为 %@，常用来%@"), "Command R", use) == "Set to Command R, often used for \(use)")
            for key in ["已设为 %@，常用来%@，%@，恢复后生效", "已设为 %@，常用来%@，%@，打开后生效"] {
                #expect(String(format: en(key), "Command R", use, "X").hasPrefix("Set to Command R, often used for \(use). X. "))
            }
        }
    }

    /// 正在进行的事不说成命令。编号或中文名改了，这里先知道。
    @Test func 进行中的事用名词_中文与动作名组件名同字() throws {
        let app = try stage.launch(isFormal: true), catalog = app.center.catalog
        let words = try #require(Bundle.main.url(forResource: "Toolkit_AppWords", withExtension: "bundle").flatMap(Bundle.init(url:)))
        let english = try #require(words.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        for (id, key, noun) in [("record.video.start", "recording.screen", "Screen Recording"), ("record.gif.start", "recording.gif", "GIF Recording")] as [(ActionID, String, String)] {
            let action = try #require(catalog.action(id))
            #expect(english.localizedString(forKey: key, value: nil, table: nil) == noun)
            #expect(Session.noun(of: action) == (Words.language == .en ? noun : action.title))
        }
        for (id, key, noun) in [("record.video", "busy.video", "Screen Recording"), ("record.gif", "busy.gif", "GIF Recording")] as [(ComponentID, String, String)] {
            #expect(english.localizedString(forKey: key, value: nil, table: nil) == noun)
            #expect(FailureNotice.nouns[id] == (Words.language == .en ? noun : catalog.component(id)?.title))
        }
        let other = try #require(catalog.action("capture.scroll.start"))
        #expect(Session.noun(of: other) == other.title)
    }
    @Test func 单独一格与按钮的旁白在英文里成句() throws {
        let words = try #require(Bundle.main.url(forResource: "Toolkit_AppWords", withExtension: "bundle").flatMap(Bundle.init(url:)))
        let english = try #require(words.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        func en(_ key: String, _ parts: String...) -> String { String(format: english.localizedString(forKey: key, value: nil, table: nil), arguments: parts) }
        #expect(en("重试「%@」", "Clipboard History") == "Try Again for “Clipboard History”" && en("完成「%@」", "Screen Recording") == "Finish “Screen Recording”")
        #expect(en("shortcut.none") == "None" && en("清除") == "Clear" && en("intake.unreadableFile") == "Can’t read the file")
    }

    /// 动作名原样放进句子：加引号、不变形，任意功能名都读得通。
    @Test func 带动作名的提示在英文里成句() throws {
        let words = try #require(Bundle.main.url(forResource: "Toolkit_AppWords", withExtension: "bundle").flatMap(Bundle.init(url:)))
        let english = try #require(words.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        func en(_ key: String, _ parts: String...) -> String { String(format: english.localizedString(forKey: key, value: nil, table: nil), arguments: parts) }
        #expect(en("正在%@", "Screen Recording") == "“Screen Recording” Is in Progress" && en("停止后才能%@", "Screenshot") == "Stop it before you use “Screenshot”")
        #expect(en("正在准备%@", "Screen Recording") == "Setting Up “Screen Recording”" && en("结束后才能%@", "Record GIF") == "End it before you use “Record GIF”" && en("回到%@", "Screen Recording") == "Back to “Screen Recording”")
        #expect(["停止%@", "暂停%@", "继续%@", "取消%@"].map { en($0, "Screen Recording") } == ["Stop", "Pause", "Resume", "Cancel"].map { "\($0) “Screen Recording”" } && en("完成%@", "Scrolling Capture") == "Finish “Scrolling Capture”")
        #expect(en("%@ %@，已暂停", "Screen Recording", "02:14") == "Screen Recording: 02:14, paused" && en("%@ %@", "Screen Recording", "Not started") == "Screen Recording: Not started")
        #expect(en("%@，需要处理", en("正在%@，%@", "Screen Recording", "2 minutes, 14 seconds")) == "“Screen Recording” in progress, 2 minutes, 14 seconds, needs attention")
        // 前半句说的是设置，后半句要写明关的是功能的窗口。
        #expect(["设置回到默认，它的窗口会关闭。快捷键不变。", "设置回到默认，它的窗口会关闭。快捷键不变，已有历史的保存时间和上限不变。"].allSatisfy { en($0).contains("the feature’s windows close") })
    }

    /// 设置窗里要往下滚才看得全的那几页，照内容的高度再画一张。
    @Test(drawing) func 设置窗的整页() async throws {
        let app = try stage.launch(isFormal: true)
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        func hidden(_ view: NSView) -> CGFloat {
            let own = (view as? NSScrollView).map { $0.frame.width < 300 ? 0 : ($0.documentView?.frame.height ?? 0) - $0.contentSize.height } ?? 0   // 窄的是侧栏，不算
            return view.subviews.map(hidden).reduce(own, max)
        }
        func hidden(on page: String) -> CGFloat {
            let content = stage.settings(app) { $0.open(page) }.contentView!
            content.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: .now + 0.03)   // 同 `picture`：页面要等一轮才摆出来
            return hidden(content)
        }
        for page in app.makeSettings(autosaveName: "").model.entries.map(\.id) {
            let more = hidden(on: page)
            if more > 0 { await stage.check("设置整页-\(page)") { stage.settings(app, height: 560 + more) { $0.open(page) } } }
        }
    }
    @Test(drawing) func 正在运行的各状态() async throws {
        let app = try stage.launch(extra: [Busy.self])
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        _ = try await app.center.start(Invocation(action: "busy.pause", source: .settings)).value.get()
        let running = RunningModel(center: app.center, runtime: app.runtime, ledger: app.ledger, features: app.pluginCenter)
        running.read(); #expect(running.rows.count == 6)
        await stage.check("正在运行-各状态") { stage.page(RunningPage(model: running)) }
    }
    @Test(drawing) func 正在运行里停不下来的与会话() async throws {
        let app = try stage.launch(extra: [Takes.self, Jam.self, Hang.self])
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        for action: ActionID in ["jam.show", "hang.show"] { _ = try await app.center.start(Invocation(action: action, source: .menu)).value.get() }
        await #expect(throws: ActionError.self) { try await app.runtime.disable(["theme.jam"]) }
        for action: ActionID in ["takes.wait", "takes.end", "takes.pause", "takes.stop"] { _ = try app.center.start(Invocation(action: action, source: .menu)) }
        defer { for session in app.center.sessions { app.center.cancel(session.id) } }
        while app.center.sessions.filter({ $0.status != nil }).count < 3 { await Task.yield() }
        let stopping = Task { try await app.runtime.disable(["theme.hang"]) }
        defer { stopping.cancel() }
        while app.runtime.state(of: "theme.hang") != .stopping { await Task.yield() }
        let running = RunningModel(center: app.center, runtime: app.runtime, ledger: app.ledger, features: app.pluginCenter)
        running.read()
        #expect(running.rows.map(\.buttons.count) == [1, 0, 1, 0, 2, 1])
        await stage.check("正在运行-停不下来") { stage.page(RunningPage(model: running)) }
        // 窗口缩到最小时的内容区。
        await stage.check("正在运行-停不下来-最窄") { stage.page(RunningPage(model: running), CGSize(width: 640 - SidebarView.width, height: 560)) }
    }
    @Test(drawing) func 提示窗() async throws {
        let app = try stage.launch(isFormal: true), catalog = app.center.catalog, version = ContentSource().current
        func show(_ name: String, _ make: () -> NSAlert) async { await stage.check("提示窗-\(name)") { let alert = make(); alert.layout(); return alert.window } }
        await show("没有重新打开") { PluginCenterDialogs.failure(tr("没有重新打开"), tr("请手动打开。")) }
        func item(_ title: String) -> PluginCenterDialogs.Unsaved { (component: "capture.pin", item: UnsavedItem(id: version, title: title, save: {})) }
        func asked(_ items: [PluginCenterDialogs.Unsaved]) async -> NSAlert {
            var shown: NSAlert?
            _ = await PluginCenterDialogs.askUnsaved(items, in: catalog, ask: { shown = $0; return .cancel }, each: { _, _ in nil })
            return shown!
        }
        let one = await asked([item("登录报错.png")]), several = await asked([item("贴图 2"), item("贴图 3")])
        await show("保存一项") { one }
        await show("退出前保存") { several }
        let history = try #require(catalog.component("clipboard.history"))
        await show("清除数据") { PluginCenterDialogs.erase(history, bytes: 18_400_000, isOn: true) }
        await show("重置设置") { PluginCenterDialogs.reset(history.id, history.title) }
        func failed(_ name: String, _ action: ActionID, _ error: ActionError) async { await show("失败-\(name)") { FailureNotice.make(action, error, catalog: catalog, openPlugins: {}).alert } }
        await failed("没有权限", "capture.shot.region", .needsPermission(.screenCapture))
        await failed("未开启", "capture.pin.fromClipboard", .disabled("capture.pin"))
        await failed("正在忙", "record.video.start", .busy("record.video", nil))
        await failed("屏幕断开", "capture.shot.region", .stale)
        await show("只用系统自带") { RequestReviewSheet.systemOnlyAlert(running: 2) }
        var shown: NSAlert?
        let ask: ProviderDialogs.Ask = { alert, _ in shown = alert; return .cancel }
        _ = await ProviderDialogs.confirmsRemoval(of: "DeepL", ask, on: nil); let removal = try #require(shown)
        await show("删除服务") { removal }
        _ = await ProviderDialogs.testFailed("DeepL", "", isKeyInvalid: true, ask); let invalid = try #require(shown)
        await show("密钥无效") { invalid }
    }
    /// 剪贴板历史的三种询问（开启前、清除、调低），提示窗由宿主画。
    @Test(drawing) func 剪贴板的提示窗() async throws {
        let app = try stage.launch(isFormal: true)
        func show(_ name: String, _ question: Question) async { await stage.check("提示窗-剪贴板-\(name)") { let alert = SystemPrompts.alert(for: question, picked: QuestionChoice(nil)); alert.layout(); return alert.window } }
        await show("开启", HistoryConsent.question(Policy(), count: 0))
        await show("开启-已有记录", HistoryConsent.question(Policy(), count: 1280))
        let prompts = AskedPrompts()
        _ = await HistoryQuestions.clear(HistorySummary(count: 1280, bytes: 1, favorites: 6), prompts)
        _ = await HistoryQuestions.lower(to: RowText.days(30), of: .url, .init(removed: 1200, favoritesExceed: true), prompts)
        await show("清除", prompts.asked[0])
        await show("调低", prompts.asked[1])
    }
    /// 要先有权限、有会话在跑、或做到一半失败才弹的提示窗。
    @Test(drawing) func 平时出不来的提示窗() async throws {
        func show(_ name: String, _ alert: NSAlert) async { await stage.check("提示窗-\(name)") { alert.layout(); return alert.window } }
        for permission in Permission.allCases {
            await show("允许-\(permission.rawValue)-去系统设置", SystemPermissions.explanation(permission, reason: "测试用途", opensSettings: true))
        }
        await show("允许-第一次", SystemPermissions.explanation(.accessibility, reason: "测试用途", opensSettings: false))

        let app = try stage.launch(isFormal: true, extra: [Film.self, Jam.self]), catalog = app.center.catalog
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        func start(_ status: SessionStatus?) async throws -> InvocationID {
            Film.status = status; Film.isPreparing = status == nil
            let call = Invocation(action: Film.take, source: .menu)
            _ = try app.center.start(call)
            while !app.center.canReveal(call.id) { await Task.yield() }
            return call.id
        }
        for (name, status) in [("录着", SessionStatus("", clock: SessionClock(elapsed: .seconds(12), runningSince: .now))), ("准备着", nil)] {
            let seat = try await start(status)
            for action: ActionID in ["capture.shot.region", "film.gif"] {
                let notice = FailureNotice.make(action, .busy(Film.id, seat), catalog: catalog, openPlugins: {}, center: app.center)
                #expect(notice.enable != nil)
                await show("占着-\(name)-\(action.rawValue)", notice.alert)
            }
            app.center.cancel(seat)
            while !app.center.sessions.isEmpty { await Task.yield() }
        }
        func failed(_ name: String, _ action: ActionID, _ error: ActionError) async { await show("失败-\(name)", FailureNotice.make(action, error, catalog: catalog, openPlugins: {}).alert) }
        await failed("缺能力", "capture.editor.openFile", .missing("没有这个"))
        await failed("要先开启", "ocr.capture.region", .missing(.translateEngine))
        await failed("先结束", "film.gif", .busy(Film.id, nil))
        await failed("不能执行", "film.gif", .notAccepted)
        await failed("内容变了", "capture.pin.fromClipboard", .stale)
        await show("清除数据-关着", PluginCenterDialogs.erase(try #require(catalog.component("clipboard.history")), bytes: 18_400_000, isOn: false))
        await show("重置设置-没有历史", PluginCenterDialogs.reset("capture.shot", "Record Screen"))

        // 走真的接线，只把弹窗那一步换成记账的。
        var shown: [NSAlert] = []
        app.dialogs.present = { alert, _ in shown.append(alert); return .alertFirstButtonReturn }
        for item in app.pluginCenter.hostItems { await app.pluginCenter.resetHostPreference(item) }
        #expect(shown.count == 3)
        for (item, alert) in zip(app.pluginCenter.hostItems, shown) { await show("重置宿主-\(item.id.rawValue)", alert) }
        shown = []
        _ = try await app.center.start(Invocation(action: "jam.show", source: .menu)).value.get()
        await app.pluginCenter.resetPreferences("theme.jam")
        await app.pluginCenter.setComponent("theme.jam", on: false)
        await app.pluginCenter.eraseData("theme.jam")
        for (index, alert) in shown.enumerated() { await show("没停干净-\(index + 1)", alert) }
    }
    /// 服务页里平时出不来的样子，各种类型的表单，和表单填到一半的几种情形。
    @Test(drawing) func 服务的各种状态() async throws {
        let free: [ProviderKind] = [.google, .azure, .niutrans, .libreTranslate], bench = ProviderBench(ProviderBench.all + free.map { ProviderBench.plain($0, .translate) })
        let list = #"{"data":[{"id":"demo-vision-7b"},{"id":"demo-vision-mini","input_modalities":["image"]},{"id":"demo-text-3b","input_modalities":["text"]}]}"#
        let vision: [ProviderField.ID: String] = [.name: "看图", .address: "https://vision.example.invalid/v1"], calendar = Calendar.current
        bench.clock = try #require(calendar.date(bySettingHour: 18, minute: 20, second: 0, of: calendar.date(byAdding: .day, value: -1, to: .now)!))
        // 首选的那一家删掉了。
        let gone = try await bench.add(.whisper, .transcribe, [.address: "http://127.0.0.1:8080"], key: nil, tested: true)
        try bench.providers.setPreferred(gone, for: .transcribe); try await bench.providers.remove(gone)
        let deepL = try await bench.add(.deepL, .translate, tested: true)
        try await bench.remember(deepL)
        let azure = try await bench.add(.azure, .translate, tested: true)
        var moved = try #require(bench.providers.draft(of: azure)); moved.values[.region] = "eastasia"; try await bench.providers.save(moved)
        bench.wire.reply.status = 401
        let youdao = try await bench.add(.youdao, .translate, [.account: "demo-app"], tested: true)
        bench.wire.reply = .init(text: #"{"choices":[{"message":{"content":"看不见"},"finish_reason":"stop"}]}"#)
        let unread = try await bench.add(.model, .ocr, vision.merging([.model: "demo-vision-7b"]) { $1 }, tested: true)
        bench.wire.reply = .init(text: list)
        for model in ["demo-text-3b", "demo-vision-mini"] {
            var draft = ProviderDraft(.model, for: .ocr)
            draft.values = vision.merging([.model: model]) { $1 }; draft.secret = Secret(ProviderBench.key); draft.models = try await bench.providers.refreshModels(for: draft)
            try await bench.providers.save(draft)
        }
        let speech = try await bench.add(.whisper, .transcribe, [.address: "http://127.0.0.1:8080"], key: nil)
        #expect(bench.model.entries.count == 7)

        func form(_ name: String) async throws { let sheet = try #require(bench.model.sheet); await stage.check("服务表单-\(name)") { stage.window(ProviderSheet(model: bench.model, sheet: sheet)) } }
        bench.model.add(); let picker = try #require(bench.model.sheet)
        await stage.check("选类型-全部") { stage.window(ProviderSheet(model: bench.model, sheet: picker)) }
        for kind in bench.model.kinds { _ = bench.form(kind, [:]); try await form(kind.id.rawValue) }
        for (name, id) in [("编辑", deepL), ("密钥无效", youdao), ("认不出样图", unread), ("没测试", speech)] { bench.model.close(); bench.model.edit(id); try await form(name) }
        let bad = bench.form(.paddleOCR, [.address: "http://ocr.example.invalid/ocr"]); bad.settle(.address); try await form("地址不对")
        bench.secrets.canWrite = false
        let unsaved = bench.form(.niutrans, [.account: "demo-app", .secret: ProviderBench.key]); unsaved.save(); #expect(await eventually { unsaved.failure != nil }); try await form("没存上")
        bench.secrets.canWrite = true
        let listed = bench.form(.model, vision.merging([.secret: ProviderBench.key, .model: "demo-vision-7b"]) { $1 })
        listed.refresh(); #expect(await eventually { listed.showsModelMenu }); try await form("列表")
        bench.wire.reply.error = URLError(.cannotConnectToHost)
        listed.refresh(); #expect(await eventually { listed.listFailure != nil }); try await form("列表没取到")
        bench.wire.reply = .init(isHeld: true)
        listed.test(); #expect(listed.isTesting); try await form("测试中"); listed.stopTest()
        bench.wire.reply = .init(error: URLError(.timedOut))
        listed.refresh(); #expect(await eventually { listed.listFailure == .noReply(mayCharge: false) }); try await form("列表没收全")
        bench.wire.reply = .init(isHeld: true)

        // 画完的那页收起得晚，会把正在进行的测试停掉，所以每张各用一份。
        func testing(_ bench: ProviderBench, _ id: ServiceID, for purpose: ServicePurpose, width: CGFloat) -> NSWindow {
            let model = ProviderSettingsModel(directory: bench.providers, ask: { _, _ in .cancel }, window: { nil })
            model.start(); model.choose(id, for: purpose); #expect(model.testing == purpose)
            let window = stage.page(ServicesPage(model, center: try! stage.launch().pluginCenter), CGSize(width: width, height: 760))
            #expect(Offstage(window).texts.contains(tr("测试中")))
            return window
        }
        let narrow = 640 - SidebarView.width
        bench.model.close()
        for (name, width) in [("各状态", 636), ("各状态-最窄", narrow)] as [(String, CGFloat)] { await stage.check("服务页-\(name)") { testing(bench, speech, for: .transcribe, width: width) } }
        // 首选的那一家名字长、密钥又失效了；名字最长的用途正在测试。
        let tight = ProviderBench([ProviderBench.plain(.azure, .translate), .chatVision]), long = try await tight.add(.azure, .translate, tested: true)
        try tight.providers.setPreferred(long, for: .translate)
        var expired = try #require(tight.providers.draft(of: long)); expired.secret = Secret("\(ProviderBench.key)2"); tight.wire.reply.status = 401
        expired.test = await tight.providers.test(expired, on: nil); try await tight.providers.save(expired)
        #expect(tight.model.preferences.first { $0.id == .translate }?.trouble != nil)
        let untested = try await tight.add(.model, .ocr, vision.merging([.model: "demo-vision-7b"]) { $1 })
        tight.wire.reply = .init(isHeld: true)
        await stage.check("服务页-各状态-首选-最窄") { testing(tight, untested, for: .ocr, width: narrow) }
        // 换成翻译在测试：用着的是系统翻译，菜单里的字最长。
        let system = ProviderBench([ProviderBench.plain(.azure, .translate), .chatVision]), other = try await system.add(.azure, .translate)
        system.wire.reply = .init(isHeld: true)
        await stage.check("服务页-各状态-换首选-最窄") { testing(system, other, for: .translate, width: narrow) }
        bench.model.cancelTrial(); bench.model.start()
        bench.providers.setSystemOnly(true)
        await stage.check("服务页-只用系统自带") { stage.page(ServicesPage(bench.model, center: try! stage.launch().pluginCenter), CGSize(width: 636, height: 760)) }
        bench.model.start(); bench.model.close(); bench.model.edit(unread); try await form("只用系统自带")
        _ = bench.form(.deepL, [:]); try await form("只用系统自带-新添加")
        bench.providers.setSystemOnly(false)
        let old = ProviderBench([.chatVision], reopening: bench)
        old.model.edit(deepL); let unsupported = try #require(old.model.sheet)
        await stage.check("服务表单-不支持") { stage.window(ProviderSheet(model: old.model, sheet: unsupported)) }

        // 每种没成的原因，按表单里控件那一列的宽度排。
        let errors: [ExternalError] = [.cancelled, .disabled("a"), .systemOnly, .stale, .noService, .badAddress, .insecureAddress, .unsuitable(.noImages), .unsuitable(.sampleUnread), .unsuitable(.noModel), .malformed, .offline, .unreachable,
                                       .redirected, .unauthorized, .forbidden, .rateLimited, .quotaExceeded, .insufficientBalance, .server(503), .noReply(mayCharge: true), .noReply(mayCharge: false), .badResponse, .noSecret]
        for (name, purpose) in [("DeepL", ServicePurpose.translate), ("看图", .ocr), ("whisper.cpp", .transcribe)] {
            await stage.check("服务表单-原因-\(purpose.rawValue)") {
                stage.window(VStack(alignment: .leading, spacing: 8) { ForEach(errors.indices, id: \.self) { FieldFailure(errors[$0].text(service: name, purpose: purpose)) } }.frame(width: 238, alignment: .leading).padding(20))
            }
        }
        var shown: NSAlert?
        let ask: ProviderDialogs.Ask = { alert, _ in shown = alert; return .cancel }
        func alert(_ name: String) async throws { let alert = try #require(shown); await stage.check("提示窗-\(name)") { alert.layout(); return alert.window } }
        _ = await ProviderDialogs.testFailed("DeepL", ExternalError.unreachable.text(service: "DeepL", purpose: .translate), isKeyInvalid: false, ask); try await alert("没通过测试")
        bench.secrets.canDelete = false
        do throws(ActionError) { try await bench.providers.remove(deepL) } catch { await ProviderDialogs.failed(ProviderDialogs.text(for: error), ask) }
        try await alert("密钥没删掉")
    }
    /// 真的发送边界生成的确认框：测试用的样本，与带免费额度、发往本机的正文。
    @Test(drawing) func 发送前的确认() async throws {
        struct Quota: ExternalAdapter {
            func draft(_ input: String, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft { RequestDraft(body: .data(Data(input.utf8), contentType: "text/plain"), content: .text(input), fee: .quota(characters: input.count)) }
            func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication { Authentication() }
            func reader() -> WholeResponse<String> { WholeResponse { String(decoding: $0, as: UTF8.self) } }
        }
        let bench = ProviderBench([.chatVision, .chatTranslation, .whisperTranscription, .modelTranscription, ProviderBench.plain(.deepL, .translate)]), client = bench.center.client(for: bench.ledger.host)
        func show(_ name: String) async throws {
            let summary = try #require(bench.reviewer.asked.last)
            await stage.check("确认框-\(name)") { stage.window(RequestReviewView(summary: summary) { _ in }.background(.page)) }
        }
        let model: [ProviderField.ID: String] = [.name: "看图", .address: "https://vision.example.invalid/v1", .model: "demo-vision-7b"]
        try await bench.add(.model, .translate, model, tested: true); try await show("测试-翻译")
        try await bench.add(.model, .ocr, model, tested: true); try await show("测试-OCR")
        try await bench.add(.model, .transcribe, [.name: "云端转写", .address: "https://asr.example.invalid", .model: "transcribe-1"], tested: true); try await show("测试-转写")
        try await bench.add(.whisper, .transcribe, [.address: "http://127.0.0.1:8080"], key: nil, tested: true); try await show("测试-本机转写")
        let id = try await bench.add(.deepL, .translate)
        _ = try await client.confirm(ExternalCall(Quota(), input: "Hello, world.", service: id)); try await show("文字")
        let local = try await bench.add(.model, .translate, [.name: "DeepL", .address: "http://127.0.0.1:11434", .model: "demo-text-3b"])
        _ = try await client.confirm(ExternalCall(Quota(), input: "Hello, world.", service: local)); try await show("本机")
    }
    /// 菜单由系统画，离屏出不来：把菜单项的字和行尾照次序列出来，只看字。
    @Test(drawing) func 菜单里的字() async throws {
        func board(_ menu: NSMenu, _ icon: StatusIcon? = nil) -> NSWindow {
            func rows(_ menu: NSMenu, _ level: CGFloat) -> [(String, String, CGFloat)] {
                menu.items.flatMap { item in item.isSeparatorItem ? [("—", "", level)] : [(level == 0 && item.title == "NSMenuItem" ? item.submenu?.title ?? "" : item.title, item.badge?.stringValue ?? item.keyEquivalent, level)] + (item.submenu.map { rows($0, level + 1) } ?? []) }
            }
            let all = rows(menu, 0)
            return stage.window(VStack(alignment: .leading, spacing: 4) {
                if let icon { Text(verbatim: icon.label).bold() }
                ForEach(all.indices, id: \.self) { index in
                    HStack { Text(verbatim: all[index].0); Spacer(minLength: 24); Text(verbatim: all[index].1).foregroundStyle(.secondary) }.padding(.leading, all[index].2 * 20)
                }
            }.padding(16).fixedSize())
        }
        await stage.check("菜单-主菜单") { board(MainMenu.make()) }

        let app = try stage.launch(isFormal: true, extra: [Film.self]), menu = NSMenu()
        let content = MenuContent(center: app.center, shortcut: app.shortcut, runtime: app.runtime, vault: app.vault, favorites: app.favorites)
        func check(_ name: String, attention: Bool = false) async {
            content.menuNeedsUpdate(menu)
            await stage.check("菜单-\(name)") { board(menu, StatusIcon(sessions: app.center.sessions, needsAttention: attention)) }
        }
        await check("平时")
        let clock = SessionClock(elapsed: .seconds(7384))
        for (name, status) in [("还没开始", nil), ("录着", SessionStatus("", clock: SessionClock(elapsed: .seconds(134.2), runningSince: .now))), ("暂停", SessionStatus("", paused: true, clock: clock)),
                               ("比例", SessionStatus("报价单.pdf", fraction: 0.4)), ("收尾", SessionStatus("", isFinishing: true))] as [(String, SessionStatus?)] {
            Film.status = status
            let call = Invocation(action: Film.take, source: .menu)
            _ = try app.center.start(call)
            while app.center.sessions.first(where: { $0.id == call.id }).map({ ($0.status == nil) == (status == nil) }) != true { await Task.yield() }
            await check(name, attention: name == "暂停")
            app.center.cancel(call.id)
            while !app.center.sessions.isEmpty { await Task.yield() }
        }
        final class Unbound: HotkeyRegistrar {
            let reserved: Set<KeyCombo> = []
            func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {}
            func unregister(_ combo: KeyCombo) {}
        }
        let folder = temporaryFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let recovering = Composition(shell: RecordingShell(), recovering: true, defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder, permissions: NoPermissions(),
                                     focus: FakeDesk().focus, registrar: Unbound(), secrets: ProviderBench.Drawer())
        let quiet = MenuContent(center: recovering.center, shortcut: { _ in nil }, runtime: recovering.runtime)
        quiet.menuNeedsUpdate(menu)
        await stage.check("菜单-恢复模式") { board(menu) }
    }
    /// 快捷键页里平时出不来的样子：没生效、停用、失效记录、顶上的两条提示，和批量修改的结果。
    @Test(drawing) func 快捷键页的状态() async throws {
        /// 系统不给的那一个键。
        final class Picky: HotkeyRegistrar {
            var reserved: Set<KeyCombo> { [KeyCombo(18, [.control, .command])] }
            private var taken: Set<KeyCombo> = [KeyCombo(19, [.control, .command])]   // 当作别的应用占着
            func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) { if !taken.insert(combo).inserted { throw .occupied } }
            func unregister(_ combo: KeyCombo) { taken.remove(combo) }
        }
        let folder = temporaryFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), taken = KeyCombo(1, [.control, .command])
        try PreferenceVault(defaults: defaults).preferences("host.hotkeys", version: 1).save([
            "capture.shot.region": HotkeyBinding(taken), "capture.shot.window": HotkeyBinding(taken), "capture.shot.display": HotkeyBinding(KeyCombo(19, [.control, .command])),
            "speech.dictation.start": HotkeyBinding(KeyCombo(2, [.control, .command]), hold: true), "gone.action": HotkeyBinding(KeyCombo(3, [.control, .command])),
        ] as [ActionID: HotkeyBinding])
        let app = Composition(shell: RecordingShell(), defaults: defaults, dataFolder: folder, permissions: NoPermissions(), focus: FakeDesk().focus, registrar: Picky(), secrets: ProviderBench.Drawer())
        app.useSystemKeys { SystemKeyList() }
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        app.hotkeys.setPaused(true, for: "capture.pin")
        let damaged = ShortcutModel(hotkeys: app.hotkeys, center: app.center, isRecovering: false) { true }
        damaged.start(); defer { damaged.stop() }
        await stage.check("快捷键状态") { stage.page(ShortcutsPage(model: damaged), CGSize(width: 636, height: 2600)) }
        // 直接画子页：经 `isShowingFixed` 画出来的是主列表。
        await stage.check("快捷键状态-固定按键") {
            let window = stage.page(FixedKeysPage(groups: app.shortcuts.fixed) {}, CGSize(width: 636, height: 1400))
            #expect(Offstage(window).words.contains { $0.contains(tr("返回快捷键")) })
            return window
        }
        // ⌘R 与 ⌘N 的用法在英文里词性不同，各看一张。
        let recorder = KeyRecorder(), r = KeyCombo(15, .command)
        recorder.begin("a", "搜索"); recorder.press(r); recorder.release(); #expect(recorder.reminded == "a")
        await stage.check("常用键-刷新") { stage.page(HStack { KeyField(title: "搜索", id: "a", binding: HotkeyBinding(r), recorder: recorder, menu: []) }.padding(20).frame(width: 360), nil) }
        func batch(_ name: String, _ prepare: () -> Void) async throws {
            prepare()
            var shown = try #require(app.shortcuts.batch)
            func view() -> NSWindow {
                switch shown.kind {
                case .defaults: stage.window(ShortcutBatchView(model: app.shortcuts, batch: shown))
                case .preset: stage.window(ShortcutPresetView(model: app.shortcuts, batch: shown))
                }
            }
            await stage.check("快捷键状态-\(name)") { view() }
            shown.isDone = true
            for index in shown.items.indices.prefix(2) where shown.items[index].failure == nil { shown.items[index].failure = app.shortcuts.text(for: .reservedBySystem) }
            await stage.check("快捷键状态-\(name)结果") { view() }
        }
        try await batch("恢复") { app.shortcuts.previewDefaults() }
        try await batch("预设") { app.shortcuts.previewPreset(of: "windows.layout") }
    }
    /// 设置、首次打开里平时出不来的样子。
    @Test(drawing) func 设置的各种状态() async throws {
        final class Asked: PermissionAccess {
            func isGranted(_ permission: Permission) -> Bool { permission == .microphone }
            func request(_ permission: Permission, reason: String) async -> Bool { false }
            func openSettings(_ permission: Permission) {}
            func wasAsked(_ permission: Permission) -> Bool { permission != .speechRecognition }
        }
        /// 系统自己占着的几个键。
        final class Reserving: HotkeyRegistrar {
            var reserved: Set<KeyCombo> = []
            func register(_ combo: KeyCombo, handler: @escaping @MainActor (Bool) -> Void) throws(HotkeyRejection) {}
            func unregister(_ combo: KeyCombo) {}
        }
        let folder = temporaryFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), registrar = Reserving()
        // 总页上的三样：开关设置读不出来、重复登记的两种、恢复模式。
        let damaged = try #require(UserDefaults(suiteName: folder.appending(path: "damaged").path))
        try PreferenceVault(defaults: damaged).preferences("host.switches", version: 1).save("坏了")
        func launch(_ defaults: UserDefaults, recovering: Bool, _ extra: [Registration]) -> Composition {
            let registrations = Composition.registrations + extra
            return Composition(shell: RecordingShell(), recovering: recovering, defaults: defaults, dataFolder: folder.appending(path: "Data"), permissions: Asked(), focus: FakeDesk().focus,
                               registrar: registrar, secrets: ProviderBench.Drawer(), registrations: registrations,
                               plugins: Composition.plugins(from: Composition.pluginHeaders + [PluginManifest(id: "state", title: "架子", symbol: "tray", components: [])], registrations))
        }
        let broken = launch(damaged, recovering: true, [Registration(plugin: "state", components: [Stuck.self]), Registration(plugin: "state", components: [Stuck.self])])
        broken.pluginCenter.start(); defer { broken.pluginCenter.stop() }
        await stage.check("设置状态-总页") { stage.page(FeaturesPage(model: broken.pluginCenter) {}, CGSize(width: 636, height: 900)) }

        let app = launch(defaults, recovering: false, [Registration(plugin: "state", components: [Stuck.self, Board.self])])
        app.pluginCenter.start(); app.shortcuts.start(); defer { app.pluginCenter.stop(); app.shortcuts.stop() }
        // 没停干净与最近一次没完成。失败只记到页面上：原来的处理会弹真的提示窗、把应用带到前台。
        app.center.onFailure = { [weak app] in app?.pluginCenter.record($0, $1) }
        _ = try? await app.center.start(Invocation(action: "state.show", source: .menu)).value.get()
        _ = try? await app.center.start(Invocation(action: "state.fail", source: .menu)).value.get()
        try? await app.runtime.disable(["state.stuck"])   // 不经页面的开关：那条路会弹真的提示窗
        await stage.check("设置状态-功能页") { stage.page(FeaturePage(model: app.pluginCenter, shortcuts: app.shortcuts, id: "state").shortcutControls(app.shortcuts), CGSize(width: 636, height: 700)) }
        await stage.check("设置状态-缺权限") { stage.page(FeaturePage(model: app.pluginCenter, shortcuts: app.shortcuts, id: "capture").shortcutControls(app.shortcuts), CGSize(width: 636, height: 900)) }
        let data = PermissionsDataModel(center: app.pluginCenter, commands: app.center, permissions: Asked())
        data.readPermissions()
        await stage.check("设置状态-权限") { stage.page(PermissionsDataPage(model: data), CGSize(width: 636, height: 420)) }

        let desk = LoginDesk()
        desk.status = .needsApproval
        let denied = LoginItemModel(desk), other = LoginDesk()
        denied.read()
        other.refusal = .failed(code: 1)
        let failed = LoginItemModel(other)
        failed.toggle()
        await stage.check("设置状态-登录项") { stage.page(CardGroup { LoginRow(model: denied); LoginRow(model: failed) }.padding(24), CGSize(width: 636, height: 180)) }

        // 窗口缩到最小时的通用页：内容区最窄。
        await stage.check("设置状态-最小宽通用") { stage.page(GeneralPage(appearance: app.appearance, login: denied), CGSize(width: 640 - SidebarView.width, height: 420)) }
        // 语言一行：没选过，和选了别的、等重新打开。
        func language(_ chosen: Language?) -> LanguageCenter {
            var stored: [String]?   // 页面出现时会重读，要真的记住
            let center = LanguageCenter(declared: ["zh-Hans", "en"], load: { stored }, save: { stored = $0 }, reopen: {})
            if let chosen { center.choose(chosen) }
            return center
        }
        for (name, chosen, width) in [("语言", nil, 636), ("语言改了", Language.en, 636), ("最小宽语言", .en, 640 - SidebarView.width)] as [(String, Language?, CGFloat)] {
            await stage.check("设置状态-\(name)") { stage.page(GeneralPage(appearance: app.appearance, login: denied, language: language(chosen)), CGSize(width: width, height: 420)) }
        }


        // 首次打开：勾了缺搭档的、建议键被系统占着。
        if let search = app.hotkeys.suggested(for: "capture.shot.region") { registrar.reserved = [search.combo] }
        let first = FirstRunModel(center: app.center, hotkeys: app.hotkeys, isEnabled: { _ in false }, isAutomatic: { false })
        first.pick(.custom)
        for feature in first.features { for part in feature.parts where part.id == "state.stuck" || part.id.rawValue.hasPrefix("capture.") { await first.choose(part.id, on: true) } }
        await stage.check("设置状态-首次打开") { let window = stage.window(FirstRunView(model: first) {}); window.backgroundColor = .page; return window }

        // 逐项处理：退出时，和全部处理完以后。
        let source = ContentSource(), second = ContentSource()
        let items = zip([source, second], ["登录报错.png", "贴图 2"]).map { one, title in
            (component: ComponentID("capture.pin"), item: UnsavedItem(id: one.current, title: title, save: {}, detail: "编辑中"))
        }
        func unsaved(_ occasion: UnsavedOccasion) -> UnsavedModel { UnsavedModel(items, for: occasion, in: app.center.catalog) { _ in items.map(\.item) } }
        let quitting = unsaved(.quitting), closing = unsaved(.closing("截图")), done = unsaved(.quitting)
        closing.setDiscarded(true, items[0].item.id); done.discardAll()
        let closed = unsaved(.closing("截图")); closed.discardAll()
        for (name, model) in [("退出", quitting), ("关闭", closing), ("可以退出", done), ("可以关闭", closed)] {
            await stage.check("设置状态-逐项处理\(name)") { UnsavedSheet.makeWindow(model) }
        }
    }
    @Test(drawing) func 带按钮的提示() async {
        func show(_ name: String, _ notice: Notice) async {
            await stage.check("提示-\(name)") {
                let strip = StatusStrip(NoticePanels.content(notice, onButton: {}, onClose: {}), kind: NoticePanels.kind(of: notice))
                return UnseenWindow(strip, size: strip.fittingSize)
            }
        }
        await show("常驻", Notice(title: "报价单.pdf", detail: "~/文稿", tone: .warning, stays: true, key: "a"))
    }
    /// 拖进来、粘贴进来的东西，在搜索面板里的几种样子。
    @Test(drawing) func 交入() async throws {
        let app = try stage.launch(isFormal: true), thumbnail = try sampleImage(app.ledger.host).cgImage(), board = NSPasteboard(name: .init("shots.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        func show(_ name: String, _ result: Result<IntakeItem, IntakeFailure>?, _ change: (IntakeModel) -> Void = { _ in }) async {
            let model = IntakeModel(center: app.center, owner: app.ledger.host, focus: FakeDesk().focus, access: .init(files: { nil }, images: { nil }, board: { board }, isDenied: { false }, enable: { _ in }, look: { _ in
                if let result { return result }
                try? await Task.sleep(for: .seconds(60)); return .failure(.many)
            }))
            model.take(.image(Data(), name: "登录报错.png"))
            if result != nil { #expect(await eventually { if case .reading = model.stage { false } else { true } }) }
            change(model)
            await stage.check("交入-\(name)") {
                let commands = ManualSource("命令"), panel = SearchPanel(center: app.center, sources: [commands, IntakeSource(model)], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil }, ask: { _ in .cancel })
                panel.layoutIfNeeded(); panel.model.open(); commands.update.last?(.finished([]))
                panel.setFrame(CGRect(x: 0, y: 0, width: SearchLayout.width, height: model.isHovering ? IntakeLayout.hovering : IntakeLayout.height(of: model)), display: false)
                return panel
            }
            model.close()
        }
        func item(_ kind: IntakeItem.Kind, _ name: String, _ detail: String?) -> IntakeItem { IntakeItem(kind: kind, name: name, detail: detail, origin: .data(Data()), thumbnail: kind == .image ? thumbnail : nil) }
        await show("图片", .success(item(.image, "登录报错.png", "1320 × 480")))
        await show("视频", .success(item(.video, "演示.mov", "18.4 MB")))
        await show("读不了", .failure(.unreadable("登录报错.png")))
        await show("松手放入", .success(item(.image, "登录报错.png", nil))) { $0.isHovering = true }
    }
    /// 搜索面板自己写的字，各种样子。结果、标签、来源的名字都是造的，两种语言里一样。
    @Test(drawing) func 搜索面板各状态() async throws {
        let files = ManualSource("Drive", order: 20, understandsTokens: true, categories: [.folders, .files]), apps = ManualSource("Ledger", order: 10, categories: [.apps]), app = try stage.launch(), web = WebSource(WebSearch(preferences: app.vault.preferences("host.search", version: 1)) { _ in true })
        func built(_ sources: [any SearchSource]) -> SearchPanel {
            let panel = SearchPanel(center: CommandRouter.stub(), sources: sources, images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil }, ask: { _ in .cancel })
            panel.layoutIfNeeded(); panel.model.open()
            return panel
        }
        func shoot(_ name: String, _ panel: SearchPanel) async {
            await stage.check("搜索-\(name)") { panel.setFrame(CGRect(x: 0, y: 0, width: SearchLayout.width, height: SearchLayout.height(of: panel.model)), display: false); return panel }
        }
        func place(_ path: String) -> SearchToken {
            let parts = path.split(separator: "/").map(String.init), all = parts.indices.map { SearchToken(id: "p\($0)", source: "Drive", title: parts[$0], symbol: "folder", value: "/" + parts[...$0].joined(separator: "/")) }
            var last = all.last!; last.trail = Array(all.dropLast()); return last
        }
        let open = SearchResult.Action(id: "open", title: "Open", symbol: "return", run: {})
        func row(_ title: String, _ category: SearchCategory, _ actions: [SearchResult.Action]? = nil) -> SearchResult {
            SearchResult(id: title, title: title, icon: .symbol(category == .folders ? "folder" : "doc"), subtitle: category == .apps ? nil : "~/Contracts", origin: "Drive", level: 0, actions: actions ?? [open, .init(id: "show", title: "Show", symbol: "folder", run: {})], category: category)
        }
        var folder = row("Q4", .folders); folder.enter = place("/Contracts/Q4")
        var cloud = row("Q4 Report.pdf", .files); cloud.isRemote = true; cloud.pinnedAt = .now; cloud.quickLook = URL(filePath: "/Q4 Report.pdf")
        let many = (1...6).map { row("Q4-\($0).pdf", .files) }

        // 各类分组：组末「全部」、进入与回上一级、还在查、来源自己说的状态。
        let panel = built([apps, files]), model = panel.model
        model.type("Q4"); apps.update.last?(.finished([row("Q4 Ledger", .apps)] + (1...5).map { row("Q4 Meter \($0)", .apps) }))
        files.update.last?(SearchBatch(items: [folder, cloud] + many, isFinal: false, counts: [.files: .init(value: 200, isExact: false)]))
        await shoot("分组", panel)
        model.select(.init(source: "Drive", item: "Q4")); files.update.last?(SearchBatch(items: [folder] + many, isFinal: true, status: "Archive", counts: [.files: .init(value: 203, isExact: false)]))
        await shoot("可以进入", panel)
        model.rewrite("Q4", [place("/Contracts/Archive/Q4"), SearchToken(id: "f", source: "Drive", title: "PDF", symbol: "doc", value: "ext:pdf", isFilter: true)]); files.update.last?(.finished(many))
        await shoot("路径与条件", panel)

        // 提示条四种原因，没有结果。
        for (name, error) in [("没有权限", .needsPermission(.accessibility)), ("查不了", .stale)] as [(String, ActionError)] {
            model.clear(); model.type("Q4"); apps.update.last?(.finished([row("Q4 Ledger", .apps)])); files.update.last?(.failed(error))
            await shoot(name, panel)
        }
        model.close()
        let bare = built([apps, web]); bare.model.type("Q4"); apps.update.last?(.finished([]))
        await shoot("没有结果-搜网页", bare)
        bare.model.type("example.com"); apps.update.last?(.finished([]))
        await shoot("网址", bare)
        var guess = row("Q4 Ledger", .apps); guess.isGuess = true
        bare.model.type("Q5"); apps.update.last?(.finished([guess]))
        await shoot("可能是", bare)
        let board = NSPasteboard(name: .init("shots.\(UUID().uuidString)")); defer { board.releaseGlobally() }
        let sums = built([MathSource { board }]); sums.model.type("12*32")
        await shoot("算式", sums); sums.model.toggleActions(); await shoot("算式-动作", sums)

        // 刚打开时的「固定」一组。
        let start = ManualSource("Drive", categories: [.files]), pinned = built([start])
        start.update.last?(.finished((1...6).map { var one = row("Q4-\($0).pdf", .files); one.pinnedAt = Date(timeIntervalSince1970: Double($0)); return one }))
        await shoot("固定", pinned)

        // 交入的两行只在没打字时都在；命令、文件夹的组末一行。
        let intake = IntakeModel(center: app.center, owner: app.ledger.host, focus: FakeDesk().focus, access: .init(files: { nil }, images: { nil }, board: { board }, isDenied: { false }, enable: { _ in }))
        let tools = ManualSource("Ledger", categories: [.commands]), entry = built([tools, IntakeSource(intake)])
        tools.update.last?(.finished([row("Q4 Ledger", .commands)]))
        await shoot("交入的两行", entry)
        for (name, meters, folders) in [("全部命令", 6, 1), ("全部文件夹", 1, 6)] {   // 分两张：两组都满时后一组在图外
            let places = ManualSource("Drive", order: 20, categories: [.folders]), ends = built([tools, places])
            ends.model.type("Q4"); tools.update.last?(.finished((1...meters).map { row("Q4 Meter \($0)", .commands) })); places.update.last?(.finished((1...folders).map { row("Q4-\($0)", .folders) }))
            await shoot(name, ends)
        }
        let engine = WebSearch(preferences: app.vault.preferences("host.search", version: 1)) { _ in true }; engine.choose(.baidu)
        await stage.check("搜索-搜网页用百度") { stage.page(WebSearchRow(web: engine).padding(20), CGSize(width: 636, height: 90)) }

        // 动作层：筛选动作、下一层、改名、确认；底栏的改动与撤销。
        let deed = SearchResult.Action(id: "move", title: "Move", symbol: "folder", effect: .change { () throws(ActionError) in SearchOutcome(text: "") })
        let one = ManualSource("Drive", categories: [.files]), acts = built([one]), layer = acts.model
        func fresh() { layer.clear(); layer.type("Q4"); one.update.last?(.finished([many[0], cloud, many[1]])) }
        fresh(); layer.toggleActions(); layer.write("zzzz")
        await shoot("动作-没有这个", acts)
        fresh(); layer.toggleActions(); layer.expand(.init(id: "with", title: "Open With…", symbol: "", run: {})) { [.init(id: "a", title: "Ledger", symbol: "", icon: .symbol("app"), effect: .rewrite(text: "", tokens: [])), .init(id: "b", title: "Meter", symbol: "", icon: .symbol("app"), effect: .rewrite(text: "", tokens: []))] }
        #expect(await eventually { layer.page?.title == "Open With" })
        await shoot("动作-下一层", acts)
        fresh(); layer.toggleActions(); layer.edit(SearchEdit(text: "Q4 Report.pdf") { _ throws(ActionError) in SearchOutcome(text: "") }, .init(id: "rename", title: "Rename…", symbol: "", run: {}))
        await shoot("动作-改名", acts)
        fresh(); layer.select(.init(source: "Drive", item: "Q4 Report.pdf")); layer.togglePreview()
        await shoot("动作-云端预览", acts)
        fresh(); layer.change(deed, of: nil) { () throws(ActionError) in try? await Task.sleep(for: .seconds(60)); throw .cancelled }; layer.showWork()
        await shoot("正在处理", acts)
        layer.cancelWork(); #expect(await eventually { !layer.isWorking })
        fresh(); layer.change(deed, of: .init(source: "Drive", item: "Q4-1.pdf")) { () throws(ActionError) in SearchOutcome(text: "Archive", undo: {}) }
        #expect(await eventually { !layer.isWorking })
        await shoot("可以撤销", acts)
        fresh(); layer.change(deed, of: nil) { () throws(ActionError) in throw .failed(.file, "Archive") }
        #expect(await eventually { !layer.isWorking })
        await shoot("没有完成", acts)
        fresh(); one.update.last?(.finished([many[1]]))
        await shoot("已失效", acts)

        // 真的命令与没开启的功能，只登记截图那一组。
        let commands = CommandSource(center: app.center, shortcut: app.shortcut, favorites: app.favorites), rest = FeatureSource(center: app.center, features: app.pluginCenter, isOn: { app.runtime.isOn($0) }, reveal: { _ in })
        app.pluginCenter.start(); defer { app.pluginCenter.stop() }
        app.favorites.pin("capture.shot.region")
        func real() -> SearchPanel { SearchPanel(center: app.center, sources: [commands, rest], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil }, ask: { _ in .cancel }) }
        let list = real(); list.layoutIfNeeded(); list.model.open()
        await shoot("命令", list)
        list.model.toggleActions(); await shoot("命令-动作", list)
        list.model.select(try #require(list.model.rows.first { $0.item.accessories.isEmpty }?.id)); list.model.toggleActions()
        await shoot("命令-动作-没固定", list)
        try await app.runtime.disable(["capture.pin"])
        list.model.type(Words.language == .en ? "pin" : "钉住"); await shoot("命令-没开启", list)
    }
    /// 交入以后另外几种样子：读着、文件夹、别的文件、没开启、做不成。
    @Test(drawing) func 交入各状态() async throws {
        let app = try stage.launch(), other = 各主题出图(), full = try other.launch(isFormal: true), board = NSPasteboard(name: .init("shots.\(UUID().uuidString)")), file = FileRef(URL(filePath: "/Q4 Report.pdf"), grant: .openPanel)
        defer { board.releaseGlobally() }
        func show(_ name: String, _ result: Result<IntakeItem, IntakeFailure>?, in app: Composition, _ change: (IntakeModel) async -> Void = { _ in }) async {
            let model = IntakeModel(center: app.center, owner: app.ledger.host, focus: FakeDesk().focus, access: .init(files: { nil }, images: { nil }, board: { board }, isDenied: { false }, enable: { _ in }, look: { _ in
                if let result { return result }
                try? await Task.sleep(for: .seconds(60)); return .failure(.many)
            }))
            model.take(.image(Data(), name: "Q4 Report.pdf"))
            if result != nil { #expect(await eventually { if case .reading = model.stage { false } else { true } }) }
            await change(model)
            await stage.check("交入-\(name)") {
                let panel = SearchPanel(center: app.center, sources: [ManualSource("Drive"), IntakeSource(model)], images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil }, ask: { _ in .cancel })
                panel.layoutIfNeeded(); panel.model.open()
                panel.setFrame(CGRect(x: 0, y: 0, width: SearchLayout.width, height: IntakeLayout.height(of: model)), display: false)
                return panel
            }
            model.close()
        }
        func item(_ kind: IntakeItem.Kind, file: FileRef? = nil) -> IntakeItem { IntakeItem(kind: kind, name: "Q4 Report.pdf", detail: "18.4 MB", origin: file.map(IntakeItem.Origin.file) ?? .data(Data()), thumbnail: nil) }
        await show("正在读取", nil, in: app)
        await show("文件夹", .success(item(.folder, file: FileRef(URL(filePath: "/Contracts"), grant: .openPanel))), in: full)
        await show("别的文件", .success(item(.other, file: file)), in: app)
        await show("别的文件-没做成", .success(item(.other, file: file)), in: app) { model in model.execute(); #expect(await eventually { model.problem != nil }) }
        await show("影片-没有能用的", .success(item(.video)), in: app)
        for (name, failure) in [("一次一个", .many), ("收不了", .promise), ("没有图片", .noImage), ("不让读", .denied)] as [(String, IntakeFailure)] { await show(name, .failure(failure), in: app) }
        try await app.runtime.disable(Set(app.center.catalog.components.filter { $0.id != .host }.map(\.id)))
        await show("图片-没开启", .success(item(.image)), in: app)
    }
    @Test(drawing) func 常用项各状态() async throws {
        let app = try stage.launch(isFormal: true), other = 各主题出图(), empty = try other.launch()
        for one in [app, empty] { one.favorites.start() }
        defer { app.favorites.stop(); empty.favorites.stop() }
        for id in empty.favorites.visible { empty.favorites.unpin(id) }
        await stage.check("常用项-空") { stage.page(FavoritesSection(store: empty.favorites).padding(20), CGSize(width: 636, height: 140)) }
        for action in app.favorites.candidates { app.favorites.pin(action.id) }
        app.favorites.isOverLimit = true
        await stage.check("常用项-满") { stage.page(FavoritesSection(store: app.favorites).padding(20), CGSize(width: 636, height: 460)) }
    }
}

@MainActor private final class AskedPrompts: Prompts {
    var asked: [Question] = []
    func ask(_ question: Question) async -> Answer { asked.append(question); return Answer(button: "cancel") }
}
