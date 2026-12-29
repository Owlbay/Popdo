import AppKit
import Contracts
import ExternalRequests
@_spi(Appearance) import Look
@testable import RequestReview
import SwiftUI
import Testing
@_spi(Appearance) import ToolkitTestSupport

/// 只回一句话的适配器，草稿由测试给。
private struct Fixed: ExternalAdapter {
    var draft: RequestDraft
    func draft(_ input: String, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft { draft }
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication { Authentication() }
    func reader() -> WholeResponse<String> { WholeResponse { String(decoding: $0, as: UTF8.self) } }
}
private let words = "Login failed: incorrect password\nPermission denied (publickey)"

/// 确认框不显示出来，离屏量尺寸、画图。文字从真正的发送边界取，与上线后走同一条路。
@MainActor @Suite struct 发送确认框 {
    func summary(_ name: String, _ address: String, purpose: ServicePurpose = .translate, model: String? = nil, isTest: Bool = false,
                         alternative: String? = nil, _ draft: RequestDraft) async throws -> RequestSummary {
        let service = ServiceConfiguration(id: "a", name: name, kind: "fixed", purpose: purpose, endpoint: try ServiceEndpoint(address), model: model)
        let reviewer = FakeReviewer(), ledger = Ledger()
        let center = ExternalCenter(directory: FakeServices(service), transport: FakeTransport(), reviewer: reviewer, log: { _ in })
        _ = try await center.client(for: ledger.host).confirm(ExternalCall(Fixed(draft: draft), input: "", service: "a", kind: isTest ? .test : .business, alternative: alternative))
        return try #require(reviewer.asked.first)
    }
    var deepL: RequestSummary { get async throws {
        try await summary("DeepL", "https://api-free.deepl.com", RequestDraft(content: .text(words), details: [ReviewRow("语言", "英语 → 简体中文")], fee: .quota(characters: words.count)))
    } }
    private var local: RequestSummary { get async throws {
        try await summary("本机模型", "http://127.0.0.1:11434", model: "demo-text-3b", RequestDraft(content: .text(words), details: [ReviewRow("指令", "译成简体中文，保留代码和数字")]))
    } }
    func picture(_ png: Data) async throws -> RequestSummary {
        try await summary("视觉模型", "https://vision.example.invalid/v1", purpose: .ocr, model: "demo-vision-7b", RequestDraft(body: .data(png, contentType: "image/png"), content: .image(png), details: [ReviewRow("指令", "识别全部文字")], fee: .metered))
    }
    let png = NSBitmapImageRep(cgImage: TestImage.make(width: 940, height: 240)).representation(using: .png, properties: [:])!
    var test: RequestSummary { get async throws {
        try await summary("DeepL", "https://api-free.deepl.com", isTest: true, RequestDraft(content: .text("Hello, world."), fee: .quota(characters: 13)))
    } }
    func recording(_ name: String, _ address: String, _ model: String, _ fee: ServiceFee) async throws -> RequestSummary {
        let sound = Data(count: 384_000), levels = [0.2, 0.4, 0.7, 0.35, 0.9, 1, 0.55, 0.6, 0.3, 0.45, 0.85]
        return try await summary(name, address, purpose: .transcribe, model: model, alternative: "重录",
                                 RequestDraft(body: .data(sound, contentType: "audio/wav"), content: .audio(ReviewAudio(data: sound, seconds: 12, levels: (0..<34).map { levels[$0 % 11] })), details: [ReviewRow("语言", "中文（普通话）")], fee: fee))
    }
    private func size(_ summary: RequestSummary) -> CGSize { NSHostingView(rootView: RequestReviewView(summary: summary) { _ in }).fittingSize }

    @Test func 标题与每一行都照画板() async throws {
        func check(_ summary: RequestSummary, _ title: String, _ rows: [(String, String)]) {
            #expect(summary.title == title && summary.rows == rows.map { ReviewRow($0.0, $0.1) })
        }
        check(try await deepL, "发送给 DeepL？", [("地址", "api-free.deepl.com"), ("语言", "英语 → 简体中文"), ("费用", "62 字符，计入免费额度")])
        check(try await local, "发送给本机模型？", [("地址", "127.0.0.1:11434，可能再转发到别处"), ("模型", "demo-text-3b"), ("指令", "译成简体中文，保留代码和数字"), ("费用", "由服务决定")])
        check(try await test, "测试 DeepL？", [("地址", "api-free.deepl.com"), ("费用", "13 字符，计入免费额度")])
        check(try await recording("云端转写", "https://asr.example.invalid", "transcribe-1", .metered), "发送录音给云端转写？",
              [("地址", "asr.example.invalid"), ("模型", "transcribe-1"), ("语言", "中文（普通话）"), ("大小", "384 KB"), ("费用", "按用量计费")])
        #expect(try await recording("whisper.cpp", "http://127.0.0.1:8080", "whisper-small", .byService).title == "发送录音给 whisper.cpp？")
        let (api, model, sample) = (try await deepL, try await local, try await test)
        #expect(api.confirm == "发送" && sample.confirm == "测试" && !api.hasModel && model.hasModel)
    }
    @Test func 图片的尺寸和大小从图片本身量出来_解不开就不给确认() async throws {
        let summary = try await picture(png)
        #expect(summary.title == "发送图片给视觉模型？" && summary.rows.map(\.title) == ["地址", "模型", "图片", "指令", "费用"])
        #expect(summary.rows[2].value.hasPrefix("940 × 240，") && summary.rows[2].value.hasSuffix(" KB"))
        await #expect(throws: ExternalError.malformed) { try await picture(Data("不是图片".utf8)) }
    }
    @Test func 尺寸与画板一致() async throws {
        #expect(size(try await deepL) == CGSize(width: 400, height: 326))      // 画板 295.5，加勾选框一行
        #expect(size(try await local) == CGSize(width: 400, height: 352))
        #expect(size(try await test).height == 246)                            // 画板 247.5
        #expect(size(try await picture(png)).width == 400)
        #expect(size(try await recording("云端转写", "https://asr.example.invalid", "transcribe-1", .metered)) == CGSize(width: 380, height: 313))   // 画板 315
    }
    @Test func 再长的内容按钮也在屏幕里_一字不少() async throws {
        let text = String(repeating: words + "\n", count: 200), summary = try await summary("DeepL", "https://api-free.deepl.com", RequestDraft(content: .text(text)))
        #expect(summary.content == .text(text) && size(summary).height < 510)
        let tall = NSBitmapImageRep(cgImage: TestImage.make(width: 400, height: 4000)).representation(using: .png, properties: [:])!
        #expect(size(try await picture(tall)).height < 580)
        // 指令、模型名也可能很长，各自限高，不把别的行和按钮挤走。
        let long = String(repeating: "保留代码和数字，", count: 250), short = size(try await local).height
        for count in [40, 250] {
            let detailed = try await self.summary("本机模型", "http://127.0.0.1:11434", model: "demo-text-3b", RequestDraft(content: .text(words), details: [ReviewRow("指令", String(long.prefix(count * 8)))]))
            #expect(size(detailed).height == short + RequestReviewView.rowLimit - 16)
        }
        let worst = try await self.summary("本机模型", "http://127.0.0.1:11434", model: String(repeating: "demo-", count: 200),
                                           RequestDraft(content: .text(text), details: [ReviewRow("语言", long), ReviewRow("指令", long)]))
        #expect(worst.rows[3].value == long && size(worst).height < 740)
    }
    @Test func 窗口按内容定大小() async throws {
        let summary = try await deepL, window = RequestReviewSheet.makeWindow(summary) { _ in }
        #expect(window.title == "发送给 DeepL？" && window.contentView?.frame.size == size(summary) && !window.styleMask.contains(.closable) && !window.isVisible)
    }
    /// 点了哪个按钮经系统的返回码传回来。「重录」不能变成「发送」。
    @Test(arguments: [ReviewChoice.confirm, .confirmAndRemember, .alternative, .cancel]) func 点了什么就回什么(choice: ReviewChoice) {
        #expect(RequestReviewSheet.choice(for: RequestReviewSheet.response(for: choice)) == choice)
    }
    /// 文字、翻译用途才有勾选框；默认不勾，勾了又去掉也算没勾。
    @Test func 勾着点发送才记住() async throws {
        let summary = try await deepL, remember = "以后发给 DeepL 不再询问"
        for (presses, expected) in [(0, ReviewChoice.confirm), (1, .confirmAndRemember), (2, .confirm)] {
            var answers: [ReviewChoice] = []
            let host = Offscreen.host(RequestReviewView(summary: summary) { answers.append($0) })
            for count in 0..<presses {
                try #require(host.labeled(remember)).press()
                #expect(await eventually { (host.labeled(remember)?.value as? Int) == (count + 1) % 2 })
            }
            try #require(host.labeled("发送")).press()
            #expect(await eventually { answers == [expected] })
        }
        for other in [try await picture(png), try await test, try await recording("云端转写", "https://asr.example.invalid", "transcribe-1", .metered)] {
            #expect(!Offscreen.host(RequestReviewView(summary: other) { _ in }).labels.contains { $0.contains("不再询问") })
        }
    }
    /// 先按默认主题建好、画过再换到暖色，与直接按暖色建的逐像素相同（主题规格 C11）。
    @Test func 换主题跟得上() async throws {
        for summary in [try await deepL, try await picture(png), try await recording("云端转写", "https://asr.example.invalid", "transcribe-1", .metered)] {
            for look in [NSAppearance.Name.aqua, .darkAqua] {
                func made() -> NSWindow { let window = RequestReviewSheet.makeWindow(summary) { _ in }; window.appearance = NSAppearance(named: look); return window }
                func bytes(_ window: NSWindow) -> Data { Offscreen.image(of: window.contentView!.superview!).dataProvider!.data! as Data }
                themed {
                    let old = made(), before = bytes(old)
                    themed(.all[1]) {
                        LookState.refresh(old)
                        let after = bytes(old)
                        #expect(after == bytes(made()), "\(summary.title)没有跟上")
                        #expect(after != before, "\(summary.title)没有变")
                    }
                }
            }
        }
    }
    @Test func 只用系统自带的询问() {
        _ = NSApplication.shared
        let alert = RequestReviewSheet.systemOnlyAlert(running: 1)
        #expect(alert.messageText == "只用系统自带？" && alert.informativeText == "停止正在进行的 1 个外接请求。发出的内容无法撤回。")
        #expect(alert.buttons.map(\.title) == ["只用系统自带", "取消"] && alert.buttons[1].keyEquivalent == "\u{1B}")
    }
}
