import AppKit
@testable import ClipboardHistory
import CommandRouting
import Contracts
import Look
@testable import Popdo
import SwiftUI
import Testing
import UniformTypeIdentifiers

/// 只记录、不显示：询问窗、提示、文件面板都停在「开着」，到测试作答或被收起。
@MainActor private final class Stage: NoticePresenting, FileDesk {
    /// 现在开着的，按先后。
    private(set) var open: [String] = [], opened: [URL] = [], revealed: [[URL]] = []
    /// 每次开出来的都记下，收起了也在。
    private(set) var history: [String] = []
    private(set) var alerts: [NSAlert] = [], picks: [FilePick] = [], press: [String: () -> Void] = [:], close: [String: () -> Void] = [:]
    private var answers: [String: (any Sendable) -> Void] = [:]
    var failsToOpen = false
    /// 给了就像正式实现那样替预览窗占用前台，窗口只在账上，不上屏。
    var focus: FocusKeeper?
    private(set) var windows: [NSWindow] = []

    private func stand<Value: Sendable>(_ name: String, as type: Value.Type) async -> Value? {
        let (stream, answer) = AsyncStream<Value>.makeStream()
        appear(name)
        answers[name] = { if let value = $0 as? Value { answer.yield(value) } }
        defer { leave(name) }
        for await value in stream { return value }   // Task 取消时循环自己结束
        return nil
    }
    private func appear(_ name: String) { open.append(name); history.append(name) }
    private func leave(_ name: String) { if let index = open.lastIndex(of: name) { open.remove(at: index) } }
    func answer(_ name: String, _ value: any Sendable) { answers[name]?(value) }

    func ask(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        alerts.append(alert)
        return await stand(alert.messageText, as: Int.self).map { NSApplication.ModalResponse(rawValue: $0) } ?? .cancel
    }
    func present(_ notice: Notice, onButton: @escaping @MainActor () -> Void, onClose: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        appear(notice.title); press[notice.title] = onButton; close[notice.title] = onClose
        return { self.leave(notice.title) }
    }
    func pick(_ request: FilePick) async -> URL? { picks.append(request); return await stand("选文件", as: URL.self) }
    func place(_ suggestedName: String, type: UTType?) async -> URL? { await stand("保存\(suggestedName)·\(type?.identifier ?? "")", as: URL.self) }
    func open(_ file: URL) async throws { if failsToOpen { throw CocoaError(.fileReadCorruptFile) }; opened.append(file) }
    func reveal(_ files: [URL]) { revealed.append(files) }
    func preview(_ file: URL, onClose: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        let name = "预览\(file.lastPathComponent)"
        let window = UnseenWindow(), hold = focus?.hold(window)
        window.isShown = true
        windows.append(window)
        appear(name)
        let shut: @MainActor () -> Void = { if window.isShown { window.close(); self.leave(name); hold?.end(); onClose() } }
        close[name] = shut
        return shut
    }
}
/// 停在计时里，由测试放行；数得出还有几个没结束。
@MainActor private final class Timers {
    private(set) var asked: [Duration] = [], running = 0
    private var fire: [() -> Void] = []
    func wait(_ duration: Duration) async throws {
        let (stream, next) = AsyncStream<Void>.makeStream()
        asked.append(duration); fire.append { next.yield() }; running += 1
        defer { running -= 1 }
        for await _ in stream { return }
        throw CancellationError()
    }
    func expire(_ index: Int) { fire[index]() }
}
private let keep = Question.Choice(label: "保存", options: [("1", "1 天"), ("7", "7 天"), ("30", "30 天"), ("90", "90 天"), ("365", "1 年"), ("0", "不限时间")].map { .init(id: $0.0, title: $0.1) }, selected: "7")
private let consent = Question(title: "从现在起记录复制的内容？", rows: [
    .init(symbol: "", title: "记录", text: "文本、网址、图片、文件"), .init(symbol: "", title: "跳过", text: "标为机密、来源不明的内容"),
    .init(symbol: "", title: "保存", text: "最多 500 条、200 MB"), .init(symbol: "", title: "注意", text: "没标为机密的密码也会记下，复制前先暂停\n连续快速复制可能漏记"),
], choice: keep, buttons: [.init(id: "no", title: "取消", role: .cancel), .init(id: "go", title: "开始记录", role: .primary)])
private let clear = Question(title: "清除剪贴板历史？", detail: "共 128 条，其中 6 条收藏。删除后无法找回。", buttons: [
    .init(id: "no", title: "取消", role: .cancel), .init(id: "all", title: "全部删除", role: .destructive), .init(id: "rest", title: "只删未收藏的", role: .destructive),
])

private let broke = Question(title: "窗口关闭，录制停了", detail: "前 03:26 已保留。", icon: .init("exclamationmark.triangle", tone: .failure),
                             buttons: [.init(id: "drop", title: "放弃", role: .destructive), .init(id: "see", title: "查看", role: .primary, isEscape: true)])

@MainActor @Suite struct 询问 {
    private let stage = Stage(), ledger = Ledger()

    @Test func 按钮从左到右排_按键跟着角色走() {
        func look(_ question: Question) -> [String] {
            SystemPrompts.alert(for: question, picked: QuestionChoice(nil)).buttons.reversed().map { button in
                let key = ["\r": "⏎", "\u{1B}": "Esc", "\u{8}": button.keyEquivalentModifierMask == .command ? "⌘⌫" : "⌫", "": "无"][button.keyEquivalent] ?? "别的"
                return "\(button.title) \(key)\(button.hasDestructiveAction ? " 红" : "") \(button.tag)"
            }
        }
        #expect(look(clear) == ["取消 Esc 1", "全部删除 无 红 2", "只删未收藏的 ⌘⌫ 红 3"])
        #expect(look(consent) == ["取消 Esc 1", "开始记录 ⏎ 2"])
        #expect(look(Question(title: "", buttons: [.init(id: "a", title: "仍然使用"), .init(id: "b", title: "取消", role: .cancel), .init(id: "c", title: "换一个", role: .primary)]))
            == ["仍然使用 无 1", "取消 Esc 2", "换一个 ⏎ 3"])
        // 唯一的按钮：回车是它，Esc 挂在另一颗看不见的上面。
        let single = SystemPrompts.alert(for: Question(title: "没有打开", detail: "文件不在原处了", buttons: [.init(id: "ok", title: "知道了", role: .cancel)]), picked: QuestionChoice(nil))
        #expect(single.buttons.map(\.title) == ["知道了"] && single.buttons[0].keyEquivalent == "\r" && single.buttons[0].tag == 1)
        #expect(single.window.contentView?.subviews.contains { ($0 as? NSButton)?.keyEquivalent == "\u{1B}" } == true)
    }

    /// 一颗按钮只能有一个按键，Esc 挂在另一颗看不见的上面，按下去算主按钮。
    @Test func 主按钮兼作Esc_危险的一侧两个键都没有() throws {
        let alert = SystemPrompts.alert(for: broke, picked: QuestionChoice(nil)), primary = try #require(alert.buttons.first { $0.title == "查看" }), drop = try #require(alert.buttons.first { $0.title == "放弃" })
        #expect(alert.buttons.map(\.title) == ["查看", "放弃"] && primary.keyEquivalent == "\r" && primary.tag == 2)
        #expect(drop.hasDestructiveAction && drop.keyEquivalent == "\u{8}" && drop.keyEquivalentModifierMask == .command && drop.tag == 1)
        let escapes = (alert.window.contentView?.subviews ?? []).compactMap { $0 as? NSButton }.filter { $0.keyEquivalent == "\u{1B}" }
        #expect(escapes.count == 1 && escapes.first?.target === primary && escapes.first?.frame.size == .zero && escapes.first?.isAccessibilityElement() == false)
        // 平时的两按钮窗不多挂一颗。
        #expect(SystemPrompts.alert(for: consent, picked: QuestionChoice(nil)).window.contentView?.subviews.contains { ($0 as? NSButton)?.isTransparent == true } == false)
    }
    @Test func 兼作Esc时_取消按它返回_危险的照样能选() async {
        let lease = ledger.hostLease(), prompts = SystemPrompts(owner: lease.owner, show: stage.ask)
        let cancelled = Task { await prompts.ask(broke) }
        #expect(await eventually { stage.open == [broke.title] })
        cancelled.cancel(); #expect(await cancelled.value == Answer(button: "see"))
        let dropping = Task { await prompts.ask(broke) }
        #expect(await eventually { stage.open == [broke.title] })
        stage.answer(broke.title, 1); #expect(await dropping.value == Answer(button: "drop"))
        lease.end(); #expect(await prompts.ask(broke) == Answer(button: "see"))
    }
    @Test func 图标没给是应用的_给了是那个符号_写错名字退回应用的() throws {
        func icon(_ icon: Question.Icon?) throws -> NSImage { try #require(SystemPrompts.alert(for: Question(title: "", icon: icon, buttons: clear.buttons), picked: QuestionChoice(nil)).icon) }
        /// 画出来的颜色，只看最不透明的一点。
        func color(_ image: NSImage) throws -> NSColor {
            let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: 80, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB))
            NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance { image.draw(in: CGRect(x: 0, y: 0, width: 80, height: 80)) }
            let points = (0..<80).flatMap { x in (0..<80).compactMap { rep.colorAt(x: x, y: $0) } }
            return try #require(points.max { $0.alphaComponent < $1.alphaComponent })
        }
        func same(_ image: NSImage, _ expected: NSColor) throws -> Bool {
            var wanted: NSColor?; NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance { wanted = expected.usingColorSpace(.sRGB) }
            let a = try color(image), b = try #require(wanted)
            return abs(a.redComponent - b.redComponent) < 0.02 && abs(a.greenComponent - b.greenComponent) < 0.02 && abs(a.blueComponent - b.blueComponent) < 0.02
        }
        #expect(try icon(nil) === NSApp.applicationIconImage && icon(.init("没有这个符号")) === NSApp.applicationIconImage)
        for (tone, expected) in [(Question.Icon.Tone.plain, NSColor.quiet), (.warning, .warning), (.failure, .failure)] {
            let image = try icon(.init(tone == .plain ? "display" : "exclamationmark.triangle", tone: tone))
            #expect(image.size.width > 36 && image.size.width < 60, "\(image.size)")
            #expect(try same(image, expected), "\(tone)")
        }
    }

    @Test func 返回按下的按钮与选中的那一项() async throws {
        let prompts = SystemPrompts(owner: ledger.host, show: stage.ask)
        let asking = Task { await prompts.ask(consent) }
        #expect(await eventually { stage.open == [consent.title] })
        let details = try #require(stage.alerts[0].accessoryView as? NSHostingView<QuestionDetails>)
        details.rootView.picked.id = "30"
        stage.answer(consent.title, 2)
        #expect(await asking.value == Answer(button: "go", choice: "30") && stage.open.isEmpty)
        let plain = Task { await prompts.ask(clear) }
        #expect(await eventually { stage.open == [clear.title] })
        #expect(stage.alerts[1].accessoryView == nil && stage.alerts[1].informativeText == clear.detail)
        stage.answer(clear.title, 3)
        #expect(await plain.value == Answer(button: "rest"))
    }

    @Test func 取消与停用都收起_按取消返回_之后不再弹() async {
        let lease = ledger.hostLease(), prompts = SystemPrompts(owner: lease.owner, show: stage.ask)
        let cancelled = Task { await prompts.ask(consent) }
        #expect(await eventually { stage.open.count == 1 })
        cancelled.cancel()
        #expect(await cancelled.value == Answer(button: "no", choice: "7") && stage.open.isEmpty)
        let left = Task { await prompts.ask(consent) }
        #expect(await eventually { stage.open.count == 1 })
        lease.end()
        #expect(await left.value == Answer(button: "no", choice: "7") && stage.open.isEmpty)
        #expect(await prompts.ask(consent).button == "no" && stage.history.count == 2 && ledger.entries().isEmpty)
    }

    /// 离屏量尺寸，不显示窗口。
    @Test func 说明行与单选的样子() {
        func size(_ question: Question) -> CGSize? { SystemPrompts.alert(for: question, picked: QuestionChoice(question.choice?.selected)).accessoryView?.frame.size }
        let card = size(consent), extra = size(Question(title: "", rows: [consent.rows[0]], choice: keep, buttons: consent.buttons))
        #expect(card?.width == 396 && (card?.height ?? 0) > 180 && (card?.height ?? 0) < 215)
        #expect(extra.map { $0.height > 80 && $0.height < 100 } == true)                          // 没有同名的行，单选自己占一行
        // 写明并到哪一行的，名称换了也并得上；写错的自己占一行。
        func renamed(_ row: Int?) -> CGSize? { var question = consent; question.choice?.label = "Keep For"; question.choice?.row = row; return size(question) }
        #expect(renamed(2) == card && renamed(nil)!.height > card!.height + 30 && renamed(9) == renamed(nil))
        let radio = size(Question(title: "", choice: keep, buttons: consent.buttons))
        #expect(radio.map { $0.width >= 228 && $0.width < 300 && $0.height > 60 } == true && size(clear) == nil)
    }
    /// 剪贴板历史真的会问的几种，画板 ClipFirst、ClipFirstForever、ClipFirstAgain。
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func 开启剪贴板历史前的几种问法_字放得下_菜单与按钮有名字(look: NSAppearance.Name) async throws {
        let forever = Policy(keep: nil, count: nil, megabytes: nil)
        var byKind = forever; byKind[.image] = 30
        let cases: [(question: Question, save: String, menu: String?)] = [
            (HistoryConsent.question(Policy(), count: 0), "最多 500 条、200 MB", "7 天"),
            (HistoryConsent.question(forever, count: 0), "条数、容量不限", "不限时间"),
            (HistoryConsent.question(forever, count: 12480), "不限时间，条数、容量不限，已有 12,480 条", nil),
            (HistoryConsent.question(byKind, count: 12480), "按类型，条数、容量不限，已有 12,480 条", nil),
        ]
        for (question, save, menu) in cases {
            let picked = QuestionChoice(question.choice?.selected), alert = SystemPrompts.alert(for: question, picked: picked)
            #expect(alert.messageText == "从现在起记录复制的内容？" && Set(alert.buttons.compactMap { $0.accessibilityTitle() }) == ["取消", "开始记录"])
            let screen = Offstage(try #require(alert.accessoryView as? NSHostingView<QuestionDetails>).rootView, width: 396, look)
            func menus() -> [String] { screen.elements.filter { $0.role == NSAccessibility.Role.popUpButton.rawValue }.map { "\($0.label ?? "没有名字")：\($0.value as? String ?? "")" } }
            #expect(menus() == (menu.map { ["保存：\($0)"] } ?? []))
            // 截断或折行的话，占的宽就比一整行窄。
            for text in ["记录", "文本、网址、图片、文件", "跳过", "标为机密、来源不明的内容", "保存", save, "注意", "没标为机密的密码也会记下，复制前先暂停\n连续快速复制可能漏记"] {
                let place = try #require(screen.elements.first { $0.value as? String == text || $0.label == text && $0.role == NSAccessibility.Role.staticText.rawValue }, "\(text)：\(screen.texts)").frame
                let needed = text.split(separator: "\n").map { (String($0) as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width }.max() ?? 0
                #expect(place.width > needed - 1 && place.minX >= 0 && place.maxX <= 396, "\(text) \(place) \(needed)")
            }
            #expect(try ink(screen, "文本、网址、图片、文件").map { look == .aqua ? $0 < 0.3 : $0 > 0.7 } == true)
            // 菜单要点开才有各项，挨个选一遍就知道齐不齐：没有的那一项显示成空的。
            for option in question.choice?.options ?? [] {
                picked.id = option.id
                #expect(await eventually { menus() == ["保存：\(option.title)"] }, "\(option.title) \(menus())")
            }
            #expect(question.choice?.options.count == (menu == nil ? nil : 6))
        }
    }
    /// 这段字最浓的一点有多亮，0 到 1。
    private func ink(_ screen: Offstage, _ text: String) throws -> CGFloat? {
        let view = screen.view, place = try #require(screen.elements.first { $0.value as? String == text || $0.label == text }).frame, rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        let points = stride(from: place.minX * scale, to: place.maxX * scale, by: 1).flatMap { x in stride(from: place.minY * scale, to: place.maxY * scale, by: 1).compactMap { rep.colorAt(x: Int(x), y: Int($0)) } }
        return points.max { $0.alphaComponent < $1.alphaComponent }?.usingColorSpace(.sRGB)?.brightnessComponent
    }
}

@MainActor @Suite struct 结果提示 {
    private let stage = Stage(), timers = Timers(), ledger = Ledger()
    private let desk = FakeDesk()
    private func center() -> SystemNotices { SystemNotices(presenter: stage, focus: desk.focus, wait: timers.wait) }

    @Test func 到时收起_同名顶掉旧的_空闲时没有定时器() async {
        let center = center(), notices = center.service(for: ledger.host)
        notices.show(Notice(title: "甲", key: "k"), onButton: nil)
        #expect(await eventually { timers.running == 1 } && timers.asked == [.seconds(4)])
        notices.show(Notice(title: "乙", key: "k"), onButton: nil)
        #expect(stage.open == ["乙"] && stage.history == ["甲", "乙"])
        #expect(await eventually { timers.running == 1 && timers.asked.count == 2 })              // 旧的定时器跟着撤掉
        timers.expire(1)
        #expect(await eventually { stage.open.isEmpty } && center.isIdle)
        #expect(await eventually { timers.running == 0 })
        notices.show(Notice(title: "没有名字的"), onButton: nil); notices.show(Notice(title: "也没有"), onButton: nil)
        #expect(stage.open == ["没有名字的", "也没有"])
        notices.dismiss(key: "没有这个")
        #expect(await eventually { timers.running == 2 })
        timers.expire(2); timers.expire(3)
        #expect(await eventually { center.isIdle && timers.running == 0 })
    }

    @Test func 按了按钮就收起_常驻的除外_常驻的能手动关() async {
        let center = center(), notices = center.service(for: ledger.host)
        var pressed = 0
        // 先收再执行：接着用同一个名字弹的下一条不会被一起收掉。
        notices.show(Notice(title: "只还原了位置", button: "重试", key: "k")) { pressed += 1; notices.show(Notice(title: "已还原", key: "k"), onButton: nil) }
        stage.press["只还原了位置"]?()
        #expect(pressed == 1 && stage.open == ["已还原"])
        stage.press["只还原了位置"]?()                                                             // 已经收起的不再响应
        #expect(pressed == 1)
        notices.dismiss(key: "k")
        #expect(stage.open.isEmpty)

        notices.show(Notice(title: "收藏占满了", button: "管理收藏", stays: true, key: "full")) { pressed += 1 }
        stage.press["收藏占满了"]?(); stage.press["收藏占满了"]?()
        #expect(pressed == 3 && stage.open == ["收藏占满了"])
        #expect(await eventually { timers.running == 0 })                                         // 常驻的从不计时
        stage.close["收藏占满了"]?()
        #expect(stage.open.isEmpty && center.isIdle)
        notices.show(Notice(title: "收藏占满了", stays: true, key: "full"), onButton: nil)
        notices.dismiss(key: "full")
        #expect(center.isIdle)
    }

    @Test func 停用时全部收起_之后不再弹() async {
        let center = center(), lease = ledger.hostLease(), notices = center.service(for: lease.owner)
        notices.show(Notice(title: "甲"), onButton: nil); notices.show(Notice(title: "乙", stays: true, key: "k"), onButton: nil)
        #expect(await eventually { timers.running == 1 })
        lease.end()
        #expect(stage.open.isEmpty && center.isIdle)
        #expect(await eventually { timers.running == 0 })
        notices.show(Notice(title: "迟到"), onButton: nil)
        #expect(stage.history == ["甲", "乙"])
    }

    @Test func 停用前的旧实例收不掉新实例的提示_两扇设置区同名互不影响() {
        let center = center(), old = ledger.hostLease(), new = ledger.hostLease()
        let late = center.service(for: old.owner), current = center.service(for: new.owner)
        old.end()
        current.show(Notice(title: "新的", stays: true, key: "k"), onButton: nil)
        late.dismiss(key: "k")
        #expect(stage.open == ["新的"])

        let other = ledger.hostLease(), beside = center.service(for: other.owner)
        beside.show(Notice(title: "另一区的", stays: true, key: "k"), onButton: nil)
        #expect(stage.open == ["新的", "另一区的"])
        beside.dismiss(key: "k")
        #expect(stage.open == ["新的"])
        current.dismiss(key: "k")
        #expect(center.isIdle)
    }

    /// 图标、文字、按钮与高度，离屏排版。
    @Test func 样子() {
        func strip(_ notice: Notice) -> (names: [String], size: CGSize) {
            let strip = StatusStrip(NoticePanels.content(notice, onButton: {}, onClose: {}), kind: .notice)
            return (strip.subviews.compactMap { ($0 as? FloatingBarButton)?.cell?.accessibilityLabel() }, strip.fittingSize)
        }
        #expect(strip(Notice(title: "已复制", tone: .done)).names.isEmpty && strip(Notice(title: "已复制", tone: .done)).size.height == 48)
        #expect(strip(Notice(title: "已达到窗口尺寸限制", tone: .warning, button: "还原")).names == ["还原"])
        let full = strip(Notice(title: "已复制，但没有存进历史", detail: "收藏占满了 200 MB", tone: .warning, button: "管理收藏", stays: true))
        #expect(full.names == ["管理收藏", "关闭"] && full.size.height == 60)
        #expect(NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil) != nil)
    }

    @Test func 新加的样子传到状态条_没给时照旧() {
        func content(_ notice: Notice) -> StatusStrip.Content { NoticePanels.content(notice, onButton: {}, onClose: {}) }
        let plain = content(Notice(title: "没有文字", detail: "a"))
        #expect(plain.lead == .symbol("info.circle", .quiet) && plain.spoken == nil && !plain.isDetailCode)
        #expect(content(Notice(title: "没有文字", showsIcon: false)).lead == .blank)
        // 完成与警告的图标就是意思本身，去不掉。
        #expect(content(Notice(title: "已复制", tone: .done, showsIcon: false)).lead == .done && content(Notice(title: "没有还原", tone: .warning, showsIcon: false)).lead == .warning)
        let copied = content(Notice(title: "已复制", detail: "密码是 1234", tone: .done, isOneLine: true, isDetailCode: true, spoken: "已复制 1 行"))
        #expect(copied.spoken == "已复制 1 行" && copied.isDetailCode && copied.detail == "密码是 1234")
        #expect(NoticePanels.kind(of: Notice(title: "")) == .notice && NoticePanels.kind(of: Notice(title: "", isOneLine: true)) == .line)
    }

    /// 主屏 1440 × 900，菜单栏 25、程序坞 70。副屏一块在右、比主屏高出一截，一块在左下。
    @Test(arguments: [
        // 选区下面放得下：外侧下缘 14 点，左边对齐
        (Notice.Place.near(CGRect(x: 100, y: 100, width: 300, height: 200)), CGPoint.zero, CGRect(x: 100, y: 900 - 300 - 14 - 48, width: 240, height: 48)),
        // 占满左半屏的窗口：落在里面，左右居中，不压程序坞
        (.near(CGRect(x: 0, y: 25, width: 720, height: 805)), .zero, CGRect(x: 240, y: 84, width: 240, height: 48)),
        // 贴着右边：往左收，离屏幕边 10 点
        (.near(CGRect(x: 1300, y: 100, width: 100, height: 50)), .zero, CGRect(x: 1440 - 10 - 240, y: 900 - 150 - 14 - 48, width: 240, height: 48)),
        // 右边副屏上方高出主屏的部分，纵坐标是负的
        (.near(CGRect(x: 1500, y: -200, width: 400, height: 100)), .zero, CGRect(x: 1500, y: 900 + 100 - 14 - 48, width: 240, height: 48)),
        // 右边副屏上铺满的窗口
        (.near(CGRect(x: 1440, y: -275, width: 1920, height: 1055)), .zero, CGRect(x: 2280, y: 134, width: 240, height: 48)),
        // 左下副屏
        (.near(CGRect(x: -900, y: 1000, width: 200, height: 100)), .zero, CGRect(x: -900, y: -200 - 14 - 48, width: 240, height: 48)),
        // 横跨两块屏：放在占得多的那块
        (.near(CGRect(x: 1340, y: 100, width: 600, height: 100)), .zero, CGRect(x: 1450, y: 900 - 200 - 14 - 48, width: 240, height: 48)),
        // 哪块屏都不在：回到主屏里
        (.near(CGRect(x: 9000, y: 9000, width: 10, height: 10)), .zero, CGRect(x: 1190, y: 84, width: 240, height: 48)),
        // 指针下方；到了屏幕底边就翻到指针上方
        (.pointer, CGPoint(x: 700, y: 500), CGRect(x: 700, y: 500 - 22 - 48, width: 240, height: 48)),
        (.pointer, CGPoint(x: 700, y: 90), CGRect(x: 580, y: 112, width: 240, height: 48)),
        (.pointer, CGPoint(x: -10, y: -500), CGRect(x: -250, y: -500 - 22 - 48, width: 240, height: 48)),
        // 顶在右边副屏的最上沿：仍在副屏，让开菜单栏
        (.pointer, CGPoint(x: 2000, y: 1200), CGRect(x: 2000, y: 1175 - 10 - 48, width: 240, height: 48)),
    ]) func 摆在哪里(_ place: Notice.Place, _ pointer: CGPoint, _ expected: CGRect) {
        let screens = [NoticePanels.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visible: CGRect(x: 0, y: 70, width: 1440, height: 805)),
                       .init(frame: CGRect(x: 1440, y: 120, width: 1920, height: 1080), visible: CGRect(x: 1440, y: 120, width: 1920, height: 1055)),
                       .init(frame: CGRect(x: -1024, y: -768, width: 1024, height: 768), visible: CGRect(x: -1024, y: -768, width: 1024, height: 743))]
        #expect(NoticePanels.frame(CGSize(width: 240, height: 48), at: place, pointer: pointer, screens: screens) == expected)
    }
}

/// 被提示按钮经交接发起的两种动作，都到测试放行才做完。
@MainActor private final class Relay: Component {
    static var finish: AsyncStream<Void>.Continuation?
    /// 开始之前（授权、等用户框选）停在这里。
    static var ready: (@Sendable () async -> Void)?
    nonisolated static let manifest = ComponentManifest(id: "relay.part", title: "接手", enabledByDefault: true, actions: [
        ActionDescriptor(id: "relay.once", title: "识别", entries: [.pipeline]), ActionDescriptor(id: "relay.long", title: "录制", entries: [.pipeline], controls: [.finish]),
    ])
    init(context: ComponentContext) throws(ActionError) {}
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        await Self.ready?()
        let (stream, next) = AsyncStream<Void>.makeStream()
        Self.finish = next
        call.report(SessionStatus("进行中"))
        for await _ in stream { break }
        return .empty
    }
    func shutdown() async throws(ActionError) {}
}

/// 不显示窗口：窗口是替身，提示不上屏。
@MainActor @Suite(.serialized) struct 提示按钮的焦点 {
    private let stage = Stage(), timers = Timers(), ledger = Ledger(), desk = FakeDesk(), window = UnseenWindow()
    private func notices(_ owner: Owner? = nil) -> any Notices {
        desk.windows = { [window] in [window] }
        return SystemNotices(presenter: stage, focus: desk.focus, wait: timers.wait).service(for: owner ?? ledger.host)
    }
    private func gate() -> (wait: @Sendable () async -> Void, open: @Sendable () -> Void) {
        let (stream, next) = AsyncStream<Void>.makeStream()
        return ({ for await _ in stream { return } }, { next.yield() })
    }

    @Test func 等一阵才开的窗口_关掉时回到原来的应用() async {
        let notices = notices(), step = gate()
        notices.show(Notice(title: "没有文字", button: "重新选")) { Task { await step.wait(); window.isShown = true } }
        #expect(!desk.focus.isListening)                                   // 光显示着不占
        stage.press["没有文字"]?()
        #expect(desk.focus.isListening)
        // 中途收起文件面板：不能这时就把前台还回去，接着开的窗口会落到后面。
        desk.focus.hold().end(); #expect(desk.given.isEmpty)
        step.open()
        #expect(await eventually { window.isShown })
        try? await Task.sleep(for: .milliseconds(20))
        #expect(desk.given.isEmpty && desk.focus.isListening)
        desk.activate(desk.b); desk.activate(.current)                     // 开着期间去过另一个应用
        window.close(); #expect(desk.given == [desk.b] && !desk.focus.isListening)
    }

    @Test func 按钮里当场开的窗口也算() async {
        let notices = notices()
        notices.show(Notice(title: "失败", button: "查看")) { window.isShown = true }
        stage.press["失败"]?(); #expect(window.isShown && desk.focus.isListening)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(desk.given.isEmpty); window.close(); #expect(desk.given == [desk.a] && !desk.focus.isListening)
    }

    @Test func 没留下窗口就在全部做完时交还一次_里面再起的也等() async {
        let notices = notices(), first = gate(), second = gate()
        notices.show(Notice(title: "没有文字", button: "重新选")) { Task { Task { await second.wait() }; await first.wait() } }
        stage.press["没有文字"]?()
        first.open(); try? await Task.sleep(for: .milliseconds(20)); #expect(desk.given.isEmpty && desk.focus.isListening)
        second.open(); #expect(await eventually { desk.given == [desk.a] } && !desk.focus.isListening)
    }

    /// 重来之后常会再弹一条「已复制」，它自己还要显示四秒。
    @Test func 里面又弹的提示不多占() async {
        let notices = notices()
        notices.show(Notice(title: "没有文字", button: "重新选", key: "k")) { Task { notices.show(Notice(title: "已复制", key: "k"), onButton: nil) } }
        stage.press["没有文字"]?()
        #expect(await eventually { stage.open == ["已复制"] && timers.running == 1 })
        #expect(await eventually { !desk.focus.isListening } && desk.given == [desk.a] && timers.running == 1)
    }

    /// 用真路由。一次性动作占到做完；录制这类持续动作只占到会话真正开始，之后用户在别的应用里操作。
    @Test(arguments: [("relay.once", true), ("relay.long", false)] as [(ActionID, Bool)])
    func 经交接发起动作_持续的占到开始_一次性的占到做完(_ action: ActionID, isHeld: Bool) async throws {
        let start = gate(); Relay.ready = start.wait; defer { Relay.ready = nil }
        let center = CommandRouter.stub(Relay.self), actionFocus = ActionFocus(center: center, focus: desk.focus)
        let lease = ledger.hostLease(), handoff = center.handoff(for: lease.owner), notices = notices(lease.owner)
        defer { withExtendedLifetime(actionFocus) {}; lease.end() }
        var returned = false
        let run: @MainActor () async -> Void = {
            do { _ = try await handoff.perform(action, at: .pipeline, input: .empty, version: nil, target: nil) } catch { Issue.record(error) }
            returned = true
        }
        notices.show(Notice(title: "断了", button: "重新开始")) { Task { await run() } }
        stage.press["断了"]?()
        #expect(await eventually { center.sessions.count == 1 })
        try? await Task.sleep(for: .milliseconds(20)); #expect(desk.focus.isListening && desk.given.isEmpty && !returned)
        start.open()
        try #require(await eventually { center.sessions.first?.status != nil && (returned || action == "relay.once") })
        try? await Task.sleep(for: .milliseconds(20))
        #expect(center.sessions.count == 1 && desk.focus.isListening == isHeld)
        // 会话进行中，关掉别处的一扇窗。
        let given = desk.given.count, other = desk.focus.hold()
        other.end(); #expect((desk.given.count > given) == !isHeld)
        Relay.finish?.yield()
        #expect(await eventually { center.sessions.isEmpty && returned && !desk.focus.isListening } && desk.given.last == desk.a)
    }

    @Test func 停用后不等它做完_没有动作的按钮与离群的都不占() async {
        let lease = ledger.hostLease(), notices = notices(lease.owner), stuck = gate(), away = gate()
        notices.show(Notice(title: "没有动作", button: "好"), onButton: nil); stage.press["没有动作"]?(); #expect(!desk.focus.isListening)
        notices.show(Notice(title: "长期", button: "开始")) { Task.detached { await away.wait() } }
        stage.press["长期"]?(); #expect(await eventually { !desk.focus.isListening })
        notices.show(Notice(title: "失败", button: "重试")) { Task { await stuck.wait() } }
        stage.press["失败"]?(); #expect(desk.focus.isListening)
        lease.end(); #expect(!desk.focus.isListening)
        stuck.open(); away.open()
        try? await Task.sleep(for: .milliseconds(20)); #expect(desk.given == [desk.a, desk.a])   // 做完时不再还第二次
    }
}

@MainActor @Suite final class 文件面板 {
    private let stage = Stage(), ledger = Ledger(), folder = temporaryFolder()
    private lazy var center = SystemFiles(desk: stage)
    private lazy var lease = ledger.hostLease()
    private var files: any FileAccess { center.service(for: lease.owner) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func contents() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }
    private func save(_ url: URL?, onChosen: @escaping @MainActor () -> Void = {}, write: @escaping @Sendable (URL) async throws -> Void) async -> Result<FileRef, ActionError> {
        let files = files
        let saving = Task { () -> Result<FileRef, ActionError> in
            do throws(ActionError) { return .success(try await files.save(suggestedName: "记录.txt", type: "public.plain-text", onChosen: onChosen, write: write)) } catch { return .failure(error) }
        }
        #expect(await eventually { stage.open == ["保存记录.txt·public.plain-text"] })
        if let url { stage.answer(stage.open[0], url) } else { saving.cancel() }
        return await saving.value
    }

    @Test func 写成才替换_取消与失败都不碰原来的_不留半成品() async throws {
        let url = folder.appending(path: "记录.txt")
        try Data("旧".utf8).write(to: url)
        var chosen = 0
        func untouched() throws -> Bool { try contents() == ["记录.txt"] && Data(contentsOf: url) == Data("旧".utf8) && ledger.entries().isEmpty }

        #expect(await save(nil, onChosen: { chosen += 1 }) { _ in Issue.record("取消了还在写") } == .failure(.cancelled))
        #expect(try untouched() && chosen == 0)
        for (error, expected) in [(CocoaError(.fileWriteOutOfSpace) as any Error, ActionError.failed(.diskFull, "磁盘空间不足，没有保存")),
                                  (NSError(domain: "编码器", code: 1, userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOSPC)]), .failed(.diskFull, "磁盘空间不足，没有保存")),
                                  (CocoaError(.fileWriteNoPermission), .failed(.file, "存不到这里，换个文件夹")), (POSIXError(.EROFS), .failed(.file, "存不到这里，换个文件夹")),
                                  // 读不到来源，换文件夹没有用
                                  (CocoaError(.fileReadNoSuchFile), .failed(.file, "没有存成")), (CocoaError(.fileReadCorruptFile), .failed(.file, "没有存成")),
                                  (CocoaError(.fileReadNoPermission, userInfo: [NSUnderlyingErrorKey: POSIXError(.EACCES)]), .failed(.file, "没有存成")), (NSError(domain: "编码器", code: 2), .failed(.file, "没有存成")),
                                  (ActionError.failed(.image, "图片坏了"), .failed(.image, "图片坏了")), (CancellationError(), .cancelled)] {
            #expect(await save(url, onChosen: { chosen += 1 }) { try Data("半".utf8).write(to: $0); throw error } == .failure(expected))
            #expect(try untouched())
        }
        #expect(chosen == 10)
        #expect(await save(url) { _ in } == .failure(.failed(.file, "没有存成")))   // 什么都没写出来
        #expect(try untouched())

        let folder = folder
        let saved = await save(url) {
            #expect($0.deletingLastPathComponent().path == folder.path)                            // 同一个文件夹，才一定同卷
            try Data("新".utf8).write(to: $0)
        }
        #expect(saved == .success(FileRef(url, grant: .ownExport)))
        #expect(try contents() == ["记录.txt"] && Data(contentsOf: url) == Data("新".utf8) && ledger.entries().isEmpty)
    }

    @Test func 写到一半取消或停用_不替换() async throws {
        let url = folder.appending(path: "记录.txt"), files = files
        try Data("旧".utf8).write(to: url)
        for isRevoked in [false, true] {
            let (written, tell) = AsyncStream<Void>.makeStream(), (resume, go) = AsyncStream<Void>.makeStream()
            let saving = Task { () -> ActionError? in
                do throws(ActionError) {
                    _ = try await files.save(suggestedName: "记录.txt", type: "public.plain-text", onChosen: {}) {
                        try Data("新".utf8).write(to: $0)
                        tell.yield()
                        await Task { for await _ in resume { break } }.value                       // 故意不响应取消
                    }
                    return nil
                } catch { return error }
            }
            #expect(await eventually { stage.open.count == 1 })
            stage.answer(stage.open[0], url)
            for await _ in written { break }
            if isRevoked { lease.end() } else { saving.cancel() }
            go.yield()
            #expect(await saving.value == (isRevoked ? .disabled(.host) : .cancelled))
            #expect(try contents() == ["记录.txt"] && Data(contentsOf: url) == Data("旧".utf8) && ledger.entries().isEmpty)
        }
    }

    @Test func 选文件_取消与停用都收起面板() async throws {
        let files = files
        func pick(_ kind: FilePick.Kind) -> Task<Result<FileRef, ActionError>, Never> {
            Task { do throws(ActionError) { return .success(try await files.pick(FilePick(kind: kind, message: "选一个"))) } catch { return .failure(error) } }
        }
        let chosen = pick(.folder)
        #expect(await eventually { stage.open == ["选文件"] })
        stage.answer("选文件", folder)
        #expect(await chosen.value == .success(FileRef(folder, grant: .openPanel)) && stage.picks[0].message == "选一个")
        let cancelled = pick(.application)
        #expect(await eventually { stage.open.count == 1 })
        cancelled.cancel()
        #expect(await cancelled.value == .failure(.cancelled) && stage.open.isEmpty)
        let left = pick(.file(["public.movie"]))
        #expect(await eventually { stage.open.count == 1 })
        lease.end()
        #expect(await left.value == .failure(.cancelled) && stage.open.isEmpty)
        #expect(await pick(.folder).value == .failure(.disabled(.host)) && stage.history.count == 3)
    }

    @Test func 打开_定位_预览() async throws {
        let first = folder.appending(path: "甲.txt"), second = folder.appending(path: "乙.txt")
        try Data().write(to: first); try Data().write(to: second)
        try await files.open(first)
        files.reveal([first, second]); files.reveal([])
        #expect(stage.opened == [first] && stage.revealed == [[first, second]])
        await #expect(throws: ActionError.failed(.file, "文件不在原处了")) { try await files.open(folder.appending(path: "没有")) }
        stage.failsToOpen = true
        await #expect(throws: ActionError.failed(.file, "打不开「甲.txt」")) { try await files.open(first) }

        files.preview(first); files.preview(second)
        #expect(stage.open == ["预览乙.txt"])                                                      // 同时只有一个
        stage.close["预览乙.txt"]?()                                                               // 用户自己关掉
        #expect(stage.open.isEmpty)
        files.preview(first)
        let other = ledger.hostLease()
        other.end()
        #expect(stage.open == ["预览甲.txt"])
        lease.end()
        #expect(stage.open.isEmpty)
        files.preview(first); files.reveal([first])
        #expect(stage.history.count == 3 && stage.revealed.count == 1)
        await #expect(throws: ActionError.disabled(.host)) { try await files.open(first) }
    }

    /// 焦点账是真的 `FocusKeeper`，窗口不上屏。
    @Test func 接着预览另一个_中途不交还焦点_最后关掉才交还一次() {
        let desk = FakeDesk(), files = files
        desk.windows = { [stage] in stage.windows }
        stage.focus = desk.focus
        files.preview(folder.appending(path: "甲"))
        desk.activate(.current)
        files.preview(folder.appending(path: "乙")); files.preview(folder.appending(path: "丙"))
        #expect(stage.open == ["预览丙"] && desk.given.isEmpty && desk.focus.isListening)
        stage.close["预览丙"]?()
        #expect(stage.open.isEmpty && desk.given == [desk.a] && !desk.focus.isListening)
        files.preview(folder.appending(path: "丁"))
        lease.end()                                                                                // 换过几次之后，停用仍收得掉最后这个
        #expect(stage.open.isEmpty)
    }
}

/// 一次把三样都打开，什么都不清理。
@MainActor private final class Careless: Component {
    nonisolated static let manifest = ComponentManifest(id: "careless", title: "粗心", enabledByDefault: true, actions: [ActionDescriptor(id: "careless.go", title: "执行")],
                                                        optional: [Capability.prompts.id, Capability.notices.id, Capability.files.id])
    static var last: Careless?
    let prompts: any Prompts, notices: any Notices, files: any FileAccess
    private(set) var answer: Answer?, picked: ActionError?
    init(context: ComponentContext) throws(ActionError) {
        prompts = try context.service(.prompts); notices = try context.service(.notices); files = try context.service(.files)
        Self.last = self
    }
    func perform(_ call: Invocation) async throws(ActionError) -> Content {
        notices.show(Notice(title: "常驻", stays: true, key: "k"), onButton: nil)
        Task { do throws(ActionError) { _ = try await files.pick(FilePick(kind: .folder)) } catch { picked = error } }
        Task { answer = await prompts.ask(clear) }
        return .empty
    }
    func shutdown() async throws(ActionError) {}
}
@MainActor private func launch(_ folder: URL, _ desk: FakeDesk, _ registrations: [Registration]) throws -> Composition {
    Composition(shell: RecordingShell(), defaults: try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)), dataFolder: folder,
                permissions: NoPermissions(), focus: desk.focus, registrations: registrations, plugins: [PluginManifest(id: "test", title: "测试", components: [Careless.manifest])])
}
@MainActor private func run(_ app: Composition) async throws -> Careless {
    _ = try await app.center.start(Invocation(action: "careless.go", source: .menu)).value.get()
    return try #require(Careless.last)
}

@MainActor @Suite(.serialized) final class 询问提示文件接入 {
    private let folder = temporaryFolder(), desk = FakeDesk()
    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func 开着三样就停用_都收起_不是释放失败() async throws {
        let stage = Stage(), notices = SystemNotices(presenter: stage, focus: desk.focus), files = SystemFiles(desk: stage)
        let app = try launch(folder, desk, [Registration(plugin: "test", components: [Careless.self], services: { app in
            app.capabilities.register(.prompts) { SystemPrompts(owner: $0, show: stage.ask) }
            app.capabilities.register(.notices) { notices.service(for: $0) }
            app.capabilities.register(.files) { files.service(for: $0) }
        })])
        let guest = try await run(app); defer { Careless.last = nil }
        #expect(await eventually { stage.open.count == 3 })
        try await app.runtime.disable(["careless"])
        #expect(await eventually { stage.open.isEmpty && guest.answer?.button == "no" && guest.picked == .cancelled })
        #expect(app.runtime.state(of: "careless") == .off && app.ledger.entries().isEmpty && notices.isIdle)
        guest.notices.show(Notice(title: "迟到"), onButton: nil)
        await #expect(throws: ActionError.disabled("careless")) { try await guest.files.pick(FilePick(kind: .folder)) }
        #expect(await guest.prompts.ask(clear).button == "no" && stage.history.count == 3)
    }

    /// 只领取，不弹出任何东西：身份先作废，三样都不会显示。
    @Test func 正式装配里三项都领得到() async throws {
        let app = try launch(folder, desk, Composition.registrations), lease = app.ledger.hostLease()
        let context = app.capabilities.context(for: lease.owner, manifest: Careless.manifest)
        let prompts = try context.service(.prompts), notices = try context.service(.notices), files = try context.service(.files)
        #expect(prompts is SystemPrompts)
        lease.end()
        notices.show(Notice(title: "不该出现"), onButton: nil); files.preview(folder); files.reveal([folder])
        #expect(await prompts.ask(clear) == Answer(button: "no"))
        await #expect(throws: ActionError.disabled(.host)) { try await files.pick(FilePick(kind: .folder)) }
        #expect(!desk.focus.isListening && !NSApp.windows.contains { $0.title == "不该出现" })
    }
}

/// 真的提示、文件面板与窗口，经正式的登记接起来。要人在场或离开时跑。
@MainActor @Suite(.serialized, .ownsScreen) final class 提示按钮的焦点上屏 {
    private let folder = temporaryFolder(), desk = FakeDesk()
    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func 点提示上的按钮_选完文件开窗口_关掉才回到原来的应用() async throws {
        let app = try launch(folder, desk, [.hostDialogs, Registration(plugin: "test", components: [Careless.self])]), lease = app.ledger.hostLease()
        let notices = try app.capabilities.context(for: lease.owner, manifest: Careless.manifest).service(.notices); defer { lease.end() }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false); defer { window.close() }
        window.isReleasedWhenClosed = false
        notices.show(Notice(title: "自动测试：没有图片", button: "选文件…", isOneLine: true, showsIcon: false)) { [desk] in
            Task {
                let panel = NSSavePanel(), choosing = Task { await Prompt.show(panel, focus: desk.focus) }
                #expect(await eventually { panel.isVisible })
                choosing.cancel(); _ = await choosing.value
                #expect(desk.given.isEmpty)
                window.orderFront(nil)
            }
        }
        let shown = try #require(NSApp.windows.first { $0.isVisible && $0.title == "自动测试：没有图片" }), button = try #require(shown.contentView?.subviews.compactMap { $0 as? FloatingBarButton }.first)
        #expect(shown.frame.height == 40)
        button.sendAction(button.action, to: button.target)
        #expect(await eventually { window.isVisible })
        try await Task.sleep(for: .milliseconds(50))
        #expect(desk.given.isEmpty && desk.focus.isListening)
        window.close(); #expect(desk.given == [desk.a] && !desk.focus.isListening)
    }
}

/// 真的提示窗、面板与预览窗。要人在场或离开时跑。
@MainActor @Suite(.serialized, .ownsScreen) final class 询问提示文件上屏 {
    private let folder = temporaryFolder(), desk = FakeDesk(), ledger = Ledger()
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func panel(_ title: String) -> NSWindow? { NSApp.windows.first { $0.isVisible && $0.title == title } }

    @Test func 询问居中或贴在窗口上_收起后焦点交还() async throws {
        let dialogs = DialogHost(focus: desk.focus), prompts = SystemPrompts(owner: ledger.host, show: dialogs.show)
        let first = Task { await prompts.ask(clear) }
        try await click("全部删除", in: "清除剪贴板历史")
        #expect(await first.value == Answer(button: "all"))
        #expect(await eventually { desk.given == [desk.a] } && !desk.focus.isListening)

        let owner = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 820, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        owner.isReleasedWhenClosed = false; owner.center(); owner.orderFront(nil)
        defer { owner.close() }
        dialogs.window = { owner }
        let second = Task { await prompts.ask(consent) }
        #expect(await eventually { owner.attachedSheet != nil })
        try await click("开始记录", in: consent.title)
        #expect(await second.value == Answer(button: "go", choice: "7"))
    }

    @Test func 唯一的按钮_回车与Esc都能关() async throws {
        let prompts = SystemPrompts(owner: ledger.host, show: DialogHost(focus: desk.focus).show)
        for (code, characters) in [(UInt16(36), "\r"), (53, "\u{1B}")] {
            let asking = Task { await prompts.ask(Question(title: "没有打开", detail: "文件不在原处了", buttons: [.init(id: "ok", title: "关闭", role: .cancel)])) }
            try await answer("没有打开", code, characters)
            #expect(await asking.value == Answer(button: "ok"))
        }
    }

    @Test func 主按钮兼作Esc_回车与Esc都是它() async throws {
        let prompts = SystemPrompts(owner: ledger.host, show: DialogHost(focus: desk.focus).show)
        for (code, characters) in [(UInt16(36), "\r"), (53, "\u{1B}")] {
            let asking = Task { await prompts.ask(broke) }
            try await answer(broke.title, code, characters)
            #expect(await asking.value == Answer(button: "see"))
        }
    }

    @Test func 提示不抢前台不收键盘_停用即收起() async throws {
        let center = SystemNotices(focus: desk.focus), lease = ledger.hostLease(), notices = center.service(for: lease.owner)
        notices.show(Notice(title: "自动测试：常驻", detail: "会立即消失", tone: .warning, button: "还原", stays: true, key: "k"), onButton: nil)
        let shown = try #require(panel("自动测试：常驻"))
        #expect(!shown.isKeyWindow && !shown.canBecomeKey && !isInFront && NSScreen.screens.contains { $0.frame.contains(shown.frame) })
        notices.show(Notice(title: "自动测试：四秒"), onButton: nil)
        #expect(panel("自动测试：四秒") != nil)
        try await Task.sleep(for: .seconds(4.5))
        #expect(panel("自动测试：四秒") == nil && panel("自动测试：常驻") != nil)
        lease.end()
        #expect(panel("自动测试：常驻") == nil && center.isIdle)
    }

    @Test func 开着真的三样就停用_屏上不留窗口() async throws {
        let app = try launch(folder, desk, [.hostDialogs, Registration(plugin: "test", components: [Careless.self])])
        let guest = try await run(app); defer { Careless.last = nil }
        #expect(await eventually { !sheets("清除剪贴板历史").isEmpty && NSApp.windows.contains { $0 is NSSavePanel && $0.isVisible } && panel("常驻") != nil })
        try await app.runtime.disable(["careless"])
        #expect(await eventually { guest.answer?.button == "no" && guest.picked == .cancelled })
        #expect(await eventually { sheets("清除剪贴板历史").isEmpty && !NSApp.windows.contains { $0 is NSSavePanel && $0.isVisible } && panel("常驻") == nil })
        #expect(app.runtime.state(of: "careless") == .off && app.ledger.entries().isEmpty)
    }

    @Test func 面板按要选的东西设好() {
        let folder = SystemFileDesk.openPanel(FilePick(kind: .folder, message: "选一个"))
        #expect(folder.canChooseDirectories && !folder.canChooseFiles && folder.message == "选一个")
        let app = SystemFileDesk.openPanel(FilePick(kind: .application))
        #expect(app.allowedContentTypes == [.application] && app.canChooseFiles && app.directoryURL?.path == "/Applications")
        let movie = SystemFileDesk.openPanel(FilePick(kind: .file(["public.movie", "com.compuserve.gif"])))
        #expect(movie.allowedContentTypes == [.movie, .gif] && !movie.canChooseDirectories && !movie.allowsMultipleSelection)
        let save = SystemFileDesk.savePanel("录屏.mp4", type: .mpeg4Movie)
        #expect(save.allowedContentTypes == [.mpeg4Movie] && save.nameFieldStringValue.hasPrefix("录屏"))
    }

    @Test func 预览窗_空格关掉_停用也关掉() async throws {
        let file = folder.appending(path: "自动测试.txt")
        try Data("你好".utf8).write(to: file)
        let lease = ledger.hostLease(), files = SystemFiles(desk: SystemFileDesk(focus: desk.focus)).service(for: lease.owner)
        files.preview(file)
        let window = try #require(panel("自动测试.txt"))
        #expect(await eventually { window.isKeyWindow })
        press(49, " ", in: window)
        #expect(!window.isVisible && window.contentView == nil && !desk.focus.isListening)
        #expect(desk.given == [desk.a])
        // 接着预览另一个：中途不交还，也不让原应用插进来。
        let other = folder.appending(path: "自动测试二.txt")
        try Data("再见".utf8).write(to: other)
        files.preview(file); files.preview(other)
        #expect(panel("自动测试.txt") == nil && desk.given == [desk.a])
        let second = try #require(panel("自动测试二.txt"))
        #expect(await eventually { second.isKeyWindow && isInFront })
        lease.end()
        #expect(panel("自动测试二.txt") == nil && desk.given == [desk.a, desk.a] && !desk.focus.isListening)
    }
}
