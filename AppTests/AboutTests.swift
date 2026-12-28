import AppKit
import AppWords
import CryptoKit
import Foundation
@_spi(Appearance) import Look
@testable import Popdo
import SwiftUI
import Synchronization
import Testing
import Updates

/// 不联网的出口：发布列表给一段现成的字节，记下问过几次。
private final class Listing: UpdateTransport {
    private let body: Data, count = Mutex(0)
    var asked: Int { count.withLock { $0 } }
    init(_ body: Data) { self.body = body }
    func get(_ url: URL, limit: Int, waitsForNetwork: Bool, receive: @escaping @Sendable (Data) throws -> Void) async throws {
        count.withLock { $0 += 1 }
        try receive(body)
    }
}

/// 打开网址、在访达里指出来、旁白念的话都记账，绝不真的打开。
@MainActor private final class Ledger {
    var opened: [URL] = [], revealed: [URL] = [], said: [String] = [], saved: [UpdateMemory] = []
}

/// 要设 TEST_RUNNER_POPDO_LANGUAGE=en 再跑一次英文；设 TEST_RUNNER_POPDO_ABOUT_SHOTS=<目录> 时把图存到那里。
@MainActor @Suite(.serialized) final class 关于页 {
    private let folder = temporaryFolder()
    deinit { try? FileManager.default.removeItem(at: folder) }
    private let ledger = Ledger()

    private static let version = AppVersion("0.3.0")!
    private static let releases = """
    [{"tag_name": "v0.3.0", "html_url": "https://github.com/Owlbay/Popdo/releases/tag/v0.3.0", "draft": false, "assets": [
      {"name": "Popdo-0.3.0-arm64.zip", "state": "uploaded", "size": 9574976, "browser_download_url": "https://github.com/a.zip"},
      {"name": "update.json", "state": "uploaded", "size": 1, "browser_download_url": "https://github.com/update.json"},
      {"name": "update.json.sig", "state": "uploaded", "size": 1, "browser_download_url": "https://github.com/update.json.sig"}]}]
    """
    private static func release(files: Bool = true) throws -> UpdateRelease {
        let body = files ? releases : #"[{"tag_name": "v0.3.0", "html_url": "https://github.com/Owlbay/Popdo/releases/tag/v0.3.0", "draft": false, "assets": []}]"#
        return try #require(try UpdateRelease.newest(in: Data(body.utf8), after: AppVersion("0.2.0")!, needsFiles: false))
    }
    private func model(_ state: UpdateState = .idle, canReplace: Bool = true, memory: UpdateMemory = UpdateMemory(), transport: Listing = Listing(Data("[]".utf8)), now: Date = Date()) throws -> UpdateModel {
        let key = try #require(UpdateKey(UpdateKey.text(for: Curve25519.Signing.PrivateKey().publicKey)))
        let updater = Updater(current: try #require(AppVersion("0.2.0")), build: 2, key: key, system: try #require(SystemVersion("15.0")), caches: folder, transport: transport) { _ in nil }
        let model = UpdateModel(updater: updater, memory: memory, canReplace: canReplace, now: { now }, save: { [ledger] in ledger.saved.append($0) }, starting: state) { _ in .postponed }
        if state == .failed(.replaceDenied) { model.didFail(.replaceDenied, leaving: folder) }   // 新版本还在，才有「在访达中显示」
        return model
    }
    private func view(_ model: UpdateModel?, now: Date = Date()) -> AboutPage {
        AboutPage(model: model, version: "0.2.0", build: "2", open: { [ledger] in ledger.opened.append($0) }, reveal: { [ledger] in ledger.revealed.append($0) },
                  now: { now }, say: { [ledger] in ledger.said.append($0) })
    }
    /// 内容区默认宽 636；窗口最小时约 430（英文侧栏更宽）。
    private func stage(_ model: UpdateModel?, width: CGFloat = 636, _ look: NSAppearance.Name = .aqua, now: Date = Date()) -> Offstage {
        let page = Offstage(view(model, now: now).background(.page), width: width, height: 460, look)
        settle(page)
        return page
    }
    /// 宽窄是量出来以后才知道的。
    private func settle(_ page: Offstage) {
        page.view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: .now + 0.03)
        page.view.layoutSubtreeIfNeeded()
    }
    private func buttons(_ page: Offstage) -> [Offstage.Element] { page.elements.filter { $0.role == NSAccessibility.Role.button.rawValue } }
    private func button(_ title: String, _ page: Offstage) -> Offstage.Element? { buttons(page).first { $0.label == title } }

    // MARK: 八种状态与八条错误

    private struct Variant {
        let name: String, state: UpdateState
        var canReplace = true
        /// 版本下面那行里要有的字。
        var texts: [String] = []
        var button: String?, isEnabled = true, hasNote = false
    }
    private static var lastSuccess: Date { Calendar.current.date(bySettingHour: 9, minute: 12, second: 0, of: Date())! }
    private func variants() throws -> [Variant] {
        let release = try Self.release(), size = Words.size(9_574_976), time = Words.date(Self.lastSuccess, .init(date: .omitted, time: .shortened))
        let found = "\(tr("有新版本 \("0.3.0")")) · \(size)"
        func failure(_ name: String, _ failure: UpdateFailure, _ text: String, _ button: String?) -> Variant {
            Variant(name: name, state: .failed(failure), texts: [text], button: button)
        }
        return [
            Variant(name: "没查过", state: .idle, button: tr("检查更新")),
            Variant(name: "正在查", state: .checking, texts: [tr("正在检查…")], button: tr("检查更新"), isEnabled: false),
            Variant(name: "已是最新", state: .upToDate, texts: ["\(tr("已是最新")) · \(tr("今天 \(time)"))"], button: tr("检查更新")),
            Variant(name: "有新版本", state: .available(release), texts: [found], button: tr("更新"), hasNote: true),
            Variant(name: "正在下载", state: .downloading(release, percent: 42), button: tr("取消")),
            Variant(name: "已下载好", state: .downloaded(Self.version), texts: [tr("\("0.3.0") 已下载")], button: tr("重新打开并更新"), hasNote: true),
            Variant(name: "正在替换", state: .installing(Self.version), texts: [tr("正在更新…")], button: tr("更新"), isEnabled: false),
            Variant(name: "不能替换", state: .available(release), canReplace: false, texts: [found], button: tr("打开下载页"), hasNote: true),
            failure("没有网络", .offline, tr("没有网络"), tr("再试一次")),
            failure("限额用完", .rateLimited, tr("GitHub 限制了检查次数，1 小时后再试"), nil),
            failure("读不到", .unreadable, tr("读不到版本信息"), tr("打开下载页")),
            failure("核对不过", .rejected(Self.version), tr("\("0.3.0") 没有通过核对，没有安装"), tr("打开下载页")),
            failure("磁盘不够", .diskFull(needs: 38_299_904), tr("磁盘空间不够，要留出 \(Words.size(40_000_000))"), tr("再试一次")),
            failure("系统太旧", .systemTooOld(Self.version, needs: SystemVersion("27.0")!), tr("\("0.3.0") 需要 macOS \("27")"), nil),
            failure("不让替换", .replaceDenied, tr("系统不让 Popdo 替换自己"), tr("在访达中显示新版本")),
            failure("打不开", .rolledBack(Self.version), tr("\("0.3.0") 打不开，已退回 \("0.2.0")"), tr("打开下载页")),
        ]
    }
    private var memory: UpdateMemory { UpdateMemory(isAutomatic: true, lastSuccess: Self.lastSuccess) }

    @Test func 每种状态的字和按钮都照模型给的() throws {
        let note = tr("更新后可能要重新允许权限")
        for one in try variants() {
            let page = stage(try model(one.state, canReplace: one.canReplace, memory: memory))
            for text in one.texts { #expect(page.texts.contains(text), "\(one.name) 缺 \(text)：\(page.texts)") }
            let names = buttons(page).compactMap(\.label)
            let own = [tr("检查更新"), tr("更新"), tr("取消"), tr("重新打开并更新"), tr("打开下载页"), tr("再试一次"), tr("在访达中显示新版本")]
            #expect(names.filter(own.contains) == [one.button].compactMap(\.self), "\(one.name)：\(names)")
            if let name = one.button { #expect(button(name, page)?.isEnabled == one.isEnabled, "\(one.name)") }
            #expect(page.texts.contains(note) == one.hasNote, "\(one.name)")
            for text in ["Popdo", tr("版本 \("0.2.0")"), tr("更新记录"), tr("反馈问题"), tr("自动检查更新")] {
                #expect(page.texts.contains(text) || names.contains(text), "\(one.name) 缺 \(text)：\(page.texts)")
            }
        }
    }
    @Test func 没有压缩包大小就不写_下载进度读得出() throws {
        let bare = stage(try model(.available(try Self.release(files: false))))
        #expect(bare.texts.contains(tr("有新版本 \("0.3.0")")) && !bare.texts.contains { $0.contains("MB") })
        let loading = stage(try model(.downloading(try Self.release(), percent: 42)))
        let bar = try #require(loading.elements.first { $0.label == tr("下载进度") })
        #expect(bar.role == NSAccessibility.Role.progressIndicator.rawValue && bar.value != nil)
    }
    @Test func 隔天写日期_版本悬停有构建号() throws {
        let day = Calendar.current.date(byAdding: .day, value: -3, to: Self.lastSuccess)!
        let page = stage(try model(.upToDate, memory: UpdateMemory(lastSuccess: day)))
        #expect(page.texts.contains("\(tr("已是最新")) · \(Words.date(day, .init(date: .abbreviated, time: .omitted)))"), "\(page.texts)")
        #expect(page.elements.contains { $0.help == tr("构建号 \("2")") })
        #expect(stage(nil).elements.contains { $0.help == tr("构建号 \("2")") })
    }
    @Test func 没有模型时只有版本和两个链接() {
        let page = stage(nil)
        #expect(page.texts.contains(tr("版本 \("0.2.0")")))
        #expect(button(tr("检查更新"), page) == nil && !page.texts.contains(tr("自动检查更新")))
        button(tr("更新记录"), page)?.press(); button(tr("反馈问题"), page)?.press()
        #expect(ledger.opened == [UpdateRepository.popdo.releases, UpdateRepository.popdo.issues] && ledger.revealed.isEmpty)
    }

    // MARK: 按钮与开关

    @Test func 打开下载页与更新内容交给浏览器_开关改的是记住的那一项() throws {
        let release = try Self.release(), blocked = stage(try model(.available(release), canReplace: false))
        button(tr("打开下载页"), blocked)?.press()
        button(tr("更新内容"), blocked)?.press()
        #expect(ledger.opened == [release.page, release.page])
        let failed = stage(try model(.failed(.unreadable)))
        button(tr("打开下载页"), failed)?.press()
        #expect(ledger.opened.last == UpdateRepository.popdo.releases)

        let model = try model(), page = stage(model)
        let toggle = try #require(page.elements.first { $0.label == tr("自动检查更新") && [NSAccessibility.Role.checkBox.rawValue, "AXSwitch"].contains($0.role ?? "") })
        toggle.press()
        #expect(model.isAutomatic && ledger.saved.last?.isAutomatic == true)
    }
    @Test func 新版本还在就在访达中显示_不在了改成打开下载页() throws {
        let app = folder.appending(path: "Popdo.app"), files = FileManager.default
        try files.createDirectory(at: app, withIntermediateDirectories: true)
        let model = try model()
        model.didFail(.replaceDenied, leaving: app)
        let page = stage(model)
        button(tr("在访达中显示新版本"), page)?.press()
        #expect(ledger.revealed == [app] && ledger.opened.isEmpty)
        // 页面开着时被清掉了：按钮还是原来那个，点了去下载页。
        try files.removeItem(at: app)
        button(tr("在访达中显示新版本"), page)?.press()
        #expect(ledger.revealed == [app] && ledger.opened == [UpdateRepository.popdo.releases])
        for gone in [app, nil] {
            model.didFail(.replaceDenied, leaving: gone)
            let page = stage(model)
            #expect(page.texts.contains(tr("系统不让 Popdo 替换自己")) && button(tr("在访达中显示新版本"), page) == nil)
            button(tr("打开下载页"), page)?.press()
        }
        #expect(ledger.opened.count == 3 && ledger.revealed.count == 1)
    }
    @Test func 检查与再试一次走模型_旁白念状态变化() async throws {
        let transport = Listing(Data("[]".utf8)), model = try model(transport: transport), page = stage(model)
        #expect(ledger.said.isEmpty)
        button(tr("检查更新"), page)?.press()
        #expect(await eventually { model.state == .upToDate && transport.asked == 1 })
        #expect(await eventually { self.ledger.said.last?.hasPrefix(tr("已是最新")) == true }, "\(ledger.said)")

        let failed = try self.model(.failed(.offline), transport: transport), again = stage(failed)
        button(tr("再试一次"), again)?.press()
        #expect(await eventually { failed.state == .upToDate && transport.asked == 2 })
    }
    @Test func 取消回到有新版本_进度每四分之一念一次() async throws {
        let release = try Self.release(), model = try model(.downloading(release, percent: 42)), page = stage(model)
        button(tr("取消"), page)?.press()
        #expect(model.state == .available(release))
        #expect(await eventually { self.ledger.said.last == "\(tr("有新版本 \("0.3.0")")) · \(Words.size(9_574_976))" }, "\(ledger.said)")
    }

    // MARK: 版面（A6）

    /// 页面里画得出字的几样，连同它们占的地方。
    private func parts(_ page: Offstage) -> [(text: String, role: String, frame: CGRect)] {
        let roles = [NSAccessibility.Role.staticText, .button, .checkBox, .progressIndicator].map(\.rawValue) + ["AXSwitch"]
        return page.elements.compactMap { element in
            guard let role = element.role, roles.contains(role), !element.frame.isNull, element.frame.width > 0 else { return nil }
            return ((element.value as? String) ?? element.label ?? "", role, element.frame)
        }
    }
    private func width(_ text: String, _ size: CGFloat) -> CGFloat { (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size)]).width }

    @Test(arguments: [636, 430] as [CGFloat]) func 各状态都放得下_不重叠_换状态时不跳(_ pageWidth: CGFloat) throws {
        var fixed: [CGRect]?
        for one in try variants() {
            let page = stage(try model(one.state, canReplace: one.canReplace, memory: memory), width: pageWidth), parts = parts(page), note = "\(one.name) \(pageWidth)"
            let version = try #require(page.elements.first { $0.label == tr("版本 \("0.2.0")") || $0.value as? String == tr("版本 \("0.2.0")") }, "\(note)").frame
            let toggle = try #require(page.elements.first { $0.label == tr("自动检查更新") && $0.role != NSAccessibility.Role.staticText.rawValue }).frame
            let records = try #require(button(tr("更新记录"), page)).frame
            if let fixed { #expect(fixed == [version, toggle, records], "\(note) 跳了：\(fixed) \([version, toggle, records])") } else { fixed = [version, toggle, records] }
            for part in parts {
                #expect(part.frame.minX >= 0 && part.frame.maxX <= pageWidth, "\(note) 出界：\(part)")
                // 一行写不下的，要折成两行，而不是截掉。
                if part.role == NSAccessibility.Role.staticText.rawValue, width(part.text, 12) > part.frame.width + 2, one.texts.contains(part.text) {
                    #expect(part.frame.height >= 27, "\(note) 截断：\(part)")
                }
                if part.role == NSAccessibility.Role.button.rawValue, part.frame.height < 40 { #expect(part.frame.width >= width(part.text, 12), "\(note) 按钮窄了：\(part)") }
            }
            for text in one.texts + (one.hasNote ? [tr("更新后可能要重新允许权限")] : []) {
                let frame = try #require(parts.first { $0.text == text }, "\(note) 没画出 \(text)").frame
                #expect(frame.maxY < toggle.minY, "\(note) 压到下面的卡片：\(text) \(frame)")
            }
            let top = parts.filter { $0.frame.maxY < toggle.minY }
            for (index, a) in top.enumerated() {
                for b in top.dropFirst(index + 1) { #expect(!a.frame.insetBy(dx: 1, dy: 1).intersects(b.frame.insetBy(dx: 1, dy: 1)), "\(note) 重叠：\(a) \(b)") }
            }
        }
    }

    private func apply(_ state: LookState) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { LookState.apply(state) }
    }
    /// 三套主题、深浅色都画得出来；要图时每套拼成一张，两列摆开全部状态。
    @Test func 各主题深浅色出图() throws {
        let folder = ProcessInfo.processInfo.environment["POPDO_ABOUT_SHOTS"].map { URL(filePath: $0) }
        let all = try variants(), old = LookState.current
        defer { apply(old) }
        for theme in Theme.all {
            for look in [NSAppearance.Name.aqua, .darkAqua] {
                for pageWidth in [636, 430] as [CGFloat] {
                    apply(LookState(theme: theme, increasesContrast: false, reducesTransparency: false))   // 这一段里不挂起，别的套件看不到换了主题
                    let height: CGFloat = 370, columns = 2, rows = (all.count + 1) / columns
                    let sheet = try #require(CGContext(data: nil, width: Int(pageWidth) * columns * 2, height: Int(height) * rows * 2, bitsPerComponent: 8, bytesPerRow: 0,
                                                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                    for (index, one) in all.enumerated() {
                        let page = Offstage(view(try model(one.state, canReplace: one.canReplace, memory: memory)).background(.page), width: pageWidth, height: height, look)
                        settle(page)
                        let size = page.view.bounds.size
                        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB))
                        rep.size = size
                        page.view.cacheDisplay(in: page.view.bounds, to: rep)
                        let image = try #require(rep.cgImage)
                        sheet.draw(image, in: CGRect(x: index % columns * image.width, y: (rows - 1 - index / columns) * image.height, width: image.width, height: image.height))
                    }
                    if let folder {
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        let whole = try #require(sheet.makeImage())
                        let png = try #require(NSBitmapImageRep(cgImage: whole).representation(using: .png, properties: [:]))
                        try png.write(to: folder.appending(path: "about-\(Words.language.rawValue)-\(theme.id)-\(look == .aqua ? "light" : "dark")-\(Int(pageWidth)).png"))
                    }
                }
            }
        }
    }

    // MARK: 侧栏

    @Test func 装进设置_排在通用一组最后_查得到() throws {
        let app = Composition(dataFolder: folder, updates: try model())
        let settings = app.makeSettings(autosaveName: "").model
        let general = settings.entries.filter { $0.section == .general }
        #expect(general.last?.id == "about" && general.last?.symbol == "info.circle")
        for query in ["关于", "版本", "更新", "about", "version", "update"] {
            settings.query = query
            #expect(settings.rows.contains { $0.id == .page("about") }, "\(query)：\(settings.rows.map(\.title))")
        }
    }
}
