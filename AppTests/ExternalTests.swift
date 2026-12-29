import AppKit
import Contracts
import ExternalRequests
@testable import Popdo
import Providers
import RequestReview
import Synchronization
import Testing

@MainActor private final class Services: ServiceDirectory {
    let changes = ChangeSignal()
    var isSystemOnly = false { didSet { changes.send() } }
    func configuration(of id: ServiceID) -> ServiceConfiguration? {
        (try? ServiceEndpoint("https://asr.example.invalid")).map { ServiceConfiguration(id: id, name: "云端转写", kind: "echo", purpose: .transcribe, endpoint: $0, model: "transcribe-1") }
    }
    func secret(for credential: CredentialReference) async throws(ExternalError) -> Secret { throw .unauthorized }
    func reviewConsent(of id: ServiceID) -> ReviewConsent? { nil }
    func setReviewConsent(_ consent: ReviewConsent?, of id: ServiceID) {}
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

/// 正式装配换成它，不碰用户的钥匙串。
private final class Drawer: SecretStore {
    let items = Mutex<[String: String]>([:])
    func read(_ id: String) async throws(ExternalError) -> Secret {
        guard let value = items.withLock({ $0[id] }) else { throw .unauthorized }
        return Secret(value)
    }
    func write(_ secret: Secret, _ id: String) async -> Bool { items.withLock { $0[id] = secret.value }; return true }
    func delete(_ id: String) async -> Bool { items.withLock { $0[id] = nil }; return true }
    func ids() async -> [String]? { items.withLock { Array($0.keys) } }
}
/// 只在 127.0.0.1 上应一次，记下收到的请求。
private final class LocalServer: Sendable {
    let port: UInt16
    private let socket: Int32, answer: Task<String, Never>
    init(_ body: String) throws {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in(sin_len: UInt8(MemoryLayout<sockaddr_in>.size), sin_family: sa_family_t(AF_INET), sin_port: 0, sin_addr: in_addr(s_addr: inet_addr("127.0.0.1")), sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isReady = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, size) == 0 && listen(socket, 1) == 0 && getsockname(socket, $0, &size) == 0 } }
        try #require(isReady)
        port = UInt16(bigEndian: address.sin_port)
        self.socket = socket
        answer = Task.detached {
            let peer = accept(socket, nil, nil)
            guard peer >= 0 else { return "" }
            defer { close(peer) }
            var buffer = [UInt8](repeating: 0, count: 4096)
            let count = read(peer, &buffer, buffer.count), reply = Array("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8)
            _ = write(peer, reply, reply.count)
            return String(decoding: buffer.prefix(max(count, 0)), as: UTF8.self)
        }
    }
    func stop() { shutdown(socket, SHUT_RDWR); close(socket) }
    var request: String { get async { await answer.value } }
}

@MainActor @Suite final class 外接请求接入 {
    private let folder = temporaryFolder(), desk = FakeDesk(), secrets = Drawer()
    private lazy var app = Composition(shell: RecordingShell(), defaults: UserDefaults(suiteName: folder.appending(path: "defaults").path)!, dataFolder: folder,
                                       permissions: NoPermissions(), focus: desk.focus, secrets: secrets, transport: SystemTransport())
    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func 没有服务时一律不发() async throws {
        let manifest = ComponentManifest(id: "demo", title: "试", enabledByDefault: true, actions: [], optional: [Capability.external.id, Capability.providers.id])
        let context = app.capabilities.context(for: app.ledger.host, manifest: manifest), client = try context.service(.external)
        await #expect(throws: ExternalError.noService) { try await client.confirm(ExternalCall(Plain(), input: "x", service: "s")) }
        app.providers.setSystemOnly(true)
        await #expect(throws: ExternalError.systemOnly) { try await client.confirm(ExternalCall(Plain(), input: "x", service: "s")) }
        #expect(try context.service(.providers).entries.isEmpty && app.ledger.entries().isEmpty)
    }
    @Test func 服务配置存进宿主自己的那一项_密钥只在钥匙串() async throws {
        app.providers.add(.chatTranslation)
        var draft = ProviderDraft(.model, for: .translate)
        draft.values = [.name: "模型", .address: "https://api.example.invalid/v1", .model: "m"]; draft.secret = Secret("sk-secret")
        try await app.providers.save(draft)
        let saved = try #require(UserDefaults(suiteName: folder.appending(path: "defaults").path)?.data(forKey: "preferences.host.providers"))
        #expect(Array(secrets.items.withLock { $0 }.values) == ["sk-secret"])
        let box = try #require(try JSONSerialization.jsonObject(with: saved) as? [String: Any]), payload = try #require((box["payload"] as? String).flatMap { Data(base64Encoded: $0) })
        #expect(String(decoding: payload, as: UTF8.self).contains("api.example.invalid") && !String(decoding: payload, as: UTF8.self).contains("sk-secret"))
        #expect(app.pluginCenter.hostItems.contains { $0.id == "host.providers" })
    }
    @Test func 重置读不出来的服务设置_原来的密钥一起清掉() async throws {
        secrets.items.withLock { $0["旧编号"] = "sk-old" }
        UserDefaults(suiteName: folder.appending(path: "defaults").path)?.set(Data("坏的".utf8), forKey: "preferences.host.providers")
        let item = try #require(app.pluginCenter.hostItems.first { $0.id == "host.providers" })
        #expect(app.providers.isSystemOnly && app.vault.damaged.contains(item.id) && secrets.items.withLock { $0.count } == 1)
        app.vault.reset(item.id); item.saveCurrent()   // 点了「重置」之后的两步
        #expect(await eventually { secrets.items.withLock { $0.isEmpty } })
    }
    /// 真的走系统网络，但只到本进程在 127.0.0.1 上开的口子。
    @Test(.timeLimit(.minutes(1))) func 本机的http服务连得上_没有放开别的明文() async throws {
        let transport = Bundle.main.infoDictionary?["NSAppTransportSecurity"] as? [String: Bool]
        #expect(transport == ["NSAllowsLocalNetworking": true])
        app.providers.add(.chatTranslation)
        for host in ["127.0.0.1", "localhost"] {
            let server = try LocalServer(#"{"data":[{"id":"demo"}]}"#)
            defer { server.stop() }
            var draft = ProviderDraft(.model, for: .translate)
            draft.values = [.name: "本机模型", .address: "http://\(host):\(server.port)"]; draft.secret = Secret("k")
            draft.models = try await app.providers.refreshModels(for: draft)
            #expect(app.providers.models(for: draft).map(\.id) == ["demo"])
            let request = await server.request
            #expect(request.hasPrefix("GET /v1/models HTTP/1.1\r\n") && request.contains("Authorization: Bearer k\r\n"))
        }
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
