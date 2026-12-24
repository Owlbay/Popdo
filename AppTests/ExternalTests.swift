import AppKit
import Contracts
import ExternalRequests
@testable import MacToolkit
import RequestReview
import Testing

@MainActor private final class Services: ServiceDirectory {
    let changes = ChangeSignal()
    var isSystemOnly = false { didSet { changes.send() } }
    func configuration(of id: ServiceID) -> ServiceConfiguration? {
        (try? ServiceEndpoint("https://asr.example.invalid")).map { ServiceConfiguration(id: id, name: "云端转写", kind: "echo", purpose: .transcribe, endpoint: $0, model: "transcribe-1") }
    }
    func secret(for credential: CredentialReference) async throws(ExternalError) -> Secret { throw .unauthorized }
}
/// 不联网，只回一句话。
private struct Echo: ExternalTransport {
    func send(_ request: URLRequest) async throws -> ExternalReply {
        ExternalReply(status: 200, body: AsyncThrowingStream { $0.yield(request.httpBody ?? Data()); $0.finish() }) {}
    }
}
private struct Plain: ExternalAdapter {
    func draft(_ input: String, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft {
        RequestDraft(body: .data(Data(input.utf8), contentType: "text/plain"), content: .text(input))
    }
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication { Authentication() }
    func reader() -> WholeResponse<String> { WholeResponse { String(decoding: $0, as: UTF8.self) } }
}

@MainActor @Suite struct 外接请求接入 {
    /// 没有服务配置之前，正式登记里的出口什么都发不出去。
    @Test func 没有服务时一律不发() async throws {
        let folder = temporaryFolder(), desk = FakeDesk()
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = Composition(shell: RecordingShell(), defaults: UserDefaults(suiteName: folder.appending(path: "defaults").path)!, dataFolder: folder,
                              permissions: NoPermissions(), focus: desk.focus)
        let manifest = ComponentManifest(id: "demo", title: "试", enabledByDefault: true, actions: [], optional: [Capability.external.id])
        let client = try app.capabilities.context(for: app.ledger.host, manifest: manifest).service(.external)
        await #expect(throws: ExternalError.systemOnly) { try await client.confirm(ExternalCall(Plain(), input: "x", service: "s")) }
        #expect(app.ledger.entries().isEmpty)
    }
}

/// 真窗口、真按键，走完整的发送边界，网络是替身。
@MainActor @Suite(.serialized, .ownsScreen) struct 发送确认窗 {
    private let services = Services(), ledger = Ledger(), desk = FakeDesk()
    private let call = ExternalCall(Plain(), input: "周四下午三点交付", service: "s", alternative: "重录")
    private func ask(on window: NSWindow? = nil) -> (Task<ReviewOutcome, any Error>, ExternalClient) {
        let reviewer = RequestReviewSheet { [desk] in let hold = desk.focus.hold(); return { hold.end() } }
        let client = ExternalCenter(directory: services, transport: Echo(), reviewer: reviewer, log: { _ in }).client(for: ledger.host)
        return (Task { [call] in try await client.confirm(call, on: window) }, client)
    }
    private var sheet: NSWindow? { NSApp.windows.first { $0.isVisible && $0.sheetParent != nil && $0.title == "发送给云端转写？" } }
    private func opened() async throws -> NSWindow {
        #expect(await eventually { sheet?.isKeyWindow == true })
        return try #require(sheet)
    }

    @Test func 回车发送_收到的就是框里那句() async throws {
        let (asking, client) = ask()
        press(36, "\r", in: try await opened())
        guard case .approved(let approval) = try await asking.value else { Issue.record("应当得到确认"); return }
        #expect(try await client.send(call, approval: approval) == "周四下午三点交付" && sheet == nil)
    }
    @Test func Esc取消_焦点交还原应用() async throws {
        let (asking, _) = ask()
        press(53, "\u{1B}", in: try await opened())
        await #expect(throws: ExternalError.cancelled) { try await asking.value }
        #expect(await eventually { sheet == nil } && ledger.entries().isEmpty)
    }
    @Test func 切到只用系统自带_框自己收起() async throws {
        let (asking, _) = ask()
        _ = try await opened()
        services.isSystemOnly = true
        await #expect(throws: ExternalError.systemOnly) { try await asking.value }
        #expect(await eventually { sheet == nil })
    }
    @Test func 贴在发起的窗口上_任务取消就收起() async throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.center(); window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let (asking, _) = ask(on: window)
        #expect(try await opened().sheetParent === window)
        asking.cancel()
        await #expect(throws: ExternalError.cancelled) { try await asking.value }
        #expect(await eventually { sheet == nil } && window.isVisible)
    }
}
