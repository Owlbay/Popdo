import AppKit
import Contracts
@testable import ExternalRequests
import Foundation
import Testing
import ToolkitTestSupport

@MainActor @Suite(.timeLimit(.minutes(1))) struct 不再询问 {
    /// 勾着「不再询问」确认过一次，还没发。
    private func remembered(_ key: String = "") async throws -> Desk {
        let desk = try Desk()
        desk.reviewer.choice = .confirmAndRemember
        _ = try await desk.approve(desk.call(key: key))
        desk.reviewer.choice = .cancel   // 之后再弹框就拿不到许可
        #expect(desk.reviewer.asked.count == 1 && desk.sent == 0)
        return desk
    }

    @Test func 勾了之后不弹框_每次仍各领一张许可各发一次() async throws {
        let desk = try await remembered()
        for text in ["第一句", "第二句"] {
            let call = desk.call(text), approval = try await desk.approve(call)
            #expect(try await desk.client.send(call, approval: approval) == "拒绝访问")
            #expect(await failure { try await desk.client.send(call, approval: approval) } == .stale)
        }
        #expect(desk.reviewer.asked.count == 1 && desk.sent == 2)
        #expect(desk.transport.requests[0].carries("第一句") && desk.transport.requests[1].carries("第二句"))
    }
    @Test func 没勾就每次都问() async throws {
        let desk = try Desk()
        for _ in 0..<2 { _ = try await desk.approve(desk.call()) }
        #expect(desk.reviewer.asked.count == 2 && desk.services.consents.isEmpty)
        #expect(desk.reviewer.asked.allSatisfy { $0.remember == "以后发给 DeepL 不再询问" })
    }
    @Test func 图片录音测试与临时换的模型照旧询问_也没有勾选框() async throws {
        let png = NSBitmapImageRep(cgImage: TestImage.make()).representation(using: .png, properties: [:])!, sound = ReviewAudio(data: Data(0...255), seconds: 1, levels: [])
        let desk = try await remembered()
        for (data, content) in [(png, ReviewContent.image(png)), (sound.data, .audio(sound))] {
            let draft = RequestDraft(body: .data(data, contentType: "application/octet-stream"), content: content)
            #expect(await failure { try await desk.approve(ExternalCall(Fixed(draft: draft), input: (), service: "s")) } == .cancelled)
        }
        #expect(await failure { try await desk.approve(desk.call(kind: .test)) } == .cancelled)
        #expect(await failure { try await desk.approve(desk.call(model: "m-9")) } == .cancelled)
        #expect(desk.reviewer.asked.count == 5 && desk.reviewer.asked.dropFirst().allSatisfy { $0.remember == nil })
        _ = try await desk.approve(desk.call())   // 问别的不影响已经记着的
        #expect(desk.reviewer.asked.count == 5)
    }
    @Test func 发给翻译服务的图片不能记住() async throws {
        let desk = try Desk(), png = NSBitmapImageRep(cgImage: TestImage.make()).representation(using: .png, properties: [:])!
        desk.reviewer.choice = .confirmAndRemember
        _ = try await desk.approve(ExternalCall(Fixed(draft: RequestDraft(body: .data(png, contentType: "image/png"), content: .image(png))), input: (), service: "s"))
        #expect(desk.reviewer.asked[0].remember == nil && desk.services.consents.isEmpty)
    }
    @Test func 别的用途不能记住() async throws {
        let desk = try Desk()
        desk.service.purpose = .ocr
        desk.reviewer.choice = .confirmAndRemember   // 就算确认框答错了
        _ = try await desk.approve(desk.call())
        #expect(desk.reviewer.asked[0].remember == nil && desk.services.consents.isEmpty)
    }
    @Test func 超过5000字符仍问一次_不清掉记着的() async throws {
        let desk = try await remembered()
        func call(_ count: Int) -> ExternalCall<Fixed> {
            let text = String(repeating: "长", count: count)
            return ExternalCall(Fixed(draft: RequestDraft(body: .data(Data(text.utf8), contentType: "text/plain"), content: .text(text))), input: (), service: "s")
        }
        _ = try await desk.approve(call(5000))
        #expect(desk.reviewer.asked.count == 1)
        #expect(await failure { try await desk.approve(call(5001)) } == .cancelled)
        #expect(desk.reviewer.asked.count == 2 && desk.reviewer.asked[1].remember == nil)   // 已经记着，不再给勾
        _ = try await desk.approve(call(5000))
        #expect(desk.reviewer.asked.count == 2)
    }

    enum Change: CaseIterable { case address, region, account, credential, model, kind, key }
    /// 目录替身不清理，所以这里核对的是出口自己的判定。
    @Test(arguments: Change.allCases) func 配置或指令变了就重新询问_改回来也不复活(change: Change) async throws {
        let desk = try await remembered("指令甲"), before = desk.service
        switch change {
        case .address: desk.service.endpoint = try ServiceEndpoint("https://api.example.invalid/v2")   // 主机没变，密钥仍可用
        case .region: desk.service.region = "us"
        case .account: desk.service.account = "app-2"
        case .credential: desk.service.credential?.version = 2
        case .model: desk.service.model = "m-2"
        case .kind: desk.service.kind = "别的"
        case .key: break
        }
        let key = change == .key ? "指令乙" : "指令甲"
        #expect(!desk.services.skipsReview(of: "s", key: key))
        #expect(await failure { try await desk.approve(desk.call(key: key)) } == .cancelled)
        #expect(desk.reviewer.asked.count == 2 && desk.reviewer.asked[1].remember != nil)
        desk.service = before
        #expect(await failure { try await desk.approve(desk.call(key: "指令甲")) } == .cancelled)
        #expect(desk.reviewer.asked.count == 3 && desk.sent == 0)
    }
    @Test func 只改名照旧不问() async throws {
        let desk = try await remembered()
        desk.service.name = "别的"
        _ = try await desk.approve(desk.call())
        #expect(desk.reviewer.asked.count == 1 && desk.services.skipsReview(of: "s"))
    }

    @Test func 不许问时_没记住就不弹框也不发() async throws {
        let desk = try Desk()
        guard case .withheld = try await desk.client.confirm(desk.call(), mayAsk: false) else { Issue.record("不该放行"); return }
        #expect(desk.reviewer.asked.isEmpty && desk.sent == 0 && desk.services.secretReads == 0 && desk.ledger.entries().isEmpty)
    }
    @Test func 不许问时_记住了照样放行() async throws {
        let desk = try await remembered()
        guard case .approved(let approval) = try await desk.client.confirm(desk.call(), mayAsk: false) else { Issue.record("应当放行"); return }
        _ = try await desk.client.send(desk.call(), approval: approval)
        #expect(desk.reviewer.asked.count == 1 && desk.sent == 1)
    }
    @Test func 只用系统自带开着时不发_关掉后接着算数() async throws {
        let desk = try await remembered(), given = try await desk.approve(desk.call())
        desk.services.isSystemOnly = true
        #expect(!given.isValid && !desk.services.skipsReview(of: "s"))
        #expect(await failure { try await desk.approve(desk.call()) } == .systemOnly)
        #expect(await failure { try await desk.client.send(desk.call(), approval: given) } == .systemOnly)
        desk.services.isSystemOnly = false
        _ = try await desk.approve(desk.call())
        #expect(desk.reviewer.asked.count == 1 && desk.sent == 0)
    }
    /// 漏发通知也要拦住。
    @Test(arguments: [false, true]) func 收回之后_没问就领到的许可作废(isSilent: Bool) async throws {
        let desk = try await remembered(), given = try await desk.approve(desk.call())
        desk.services.isSilent = isSilent
        desk.services.setReviewConsent(nil, of: "s")
        #expect(await failure { try await desk.client.send(desk.call(), approval: given) } == .stale && desk.sent == 0)
        #expect(await failure { try await desk.approve(desk.call()) } == .cancelled)
    }
    @Test func 确认框开着时改了配置_勾了也不记() async throws {
        let desk = try Desk(), gate = Gate()
        desk.reviewer.open = gate; desk.reviewer.choice = .confirmAndRemember
        let asking = Task { await failure { try await desk.approve(desk.call()) } }
        #expect(await eventually { gate.arrivals == 1 })
        desk.service.account = "app-2"
        gate.open()
        #expect(await asking.value == .stale && desk.services.consents.isEmpty)
    }
    @Test func 记录写明是没问就发的_仍不含内容() async throws {
        let desk = try await remembered("指令甲"), call = desk.call(key: "指令甲")
        _ = try await desk.client.send(call, approval: try await desk.approve(call))
        desk.services.consents = [:]; desk.reviewer.choice = .confirm
        _ = try await desk.client.send(call, approval: try await desk.approve(call))
        #expect(desk.records.map(\.isUnasked) == [true, false] && desk.records.allSatisfy { $0.isSent && $0.outcome == "ok" })
        let text = String(reflecting: desk.records)
        for word in [Desk.text, "指令甲", "example", "DeepL", "m-1"] { #expect(!text.contains(word), "\(word)") }
    }
}
