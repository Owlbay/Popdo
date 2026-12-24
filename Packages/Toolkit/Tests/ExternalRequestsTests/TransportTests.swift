import Contracts
@testable import ExternalRequests
import Foundation
import Synchronization
import Testing
import ToolkitTestSupport

/// 接管 URLSession 的请求，不碰网络。照主机名演一种情况。
private final class Stub: URLProtocol, @unchecked Sendable {
    static let seen = Mutex<[String]>([]), stopped = Mutex<[String]>([])
    static func count(_ host: String) -> Int { seen.withLock { $0.count { $0 == host } } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    private var host: String { request.url?.host() ?? "" }
    private func reply(_ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse { HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)! }
    override func startLoading() {
        Self.seen.withLock { $0.append(host) }
        switch host {
        case "redirect.invalid":
            var next = request
            next.url = URL(string: "https://elsewhere.invalid/")
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: reply(307, ["Location": "https://elsewhere.invalid/"]))
        case "lost.invalid": client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        case "hang.invalid": break
        case "endless.invalid", "center.invalid":   // 不断开就一直说下去
            client?.urlProtocol(self, didReceive: reply(200), cacheStoragePolicy: .notAllowed)
            Thread.detachNewThread { [self] in
                while !isStopped.withLock({ $0 }) { client?.urlProtocol(self, didLoad: Data("字".utf8)); Thread.sleep(forTimeInterval: 0.005) }
            }
        default:
            client?.urlProtocol(self, didReceive: reply(host == "denied.invalid" ? 401 : 200), cacheStoragePolicy: .allowed)
            client?.urlProtocol(self, didLoad: Data("一".utf8))
            client?.urlProtocol(self, didLoad: Data("二".utf8))
            if host == "half.invalid" { client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)) } else { client?.urlProtocolDidFinishLoading(self) }
        }
    }
    private let isStopped = Mutex(false)
    override func stopLoading() { isStopped.withLock { $0 = true }; Self.stopped.withLock { $0.append(host) } }
}

/// 只在本机回环上收一次、不回话就断开的服务。系统数的「已发出」只有真的连接才有，`Stub` 演不出来。
private final class Listener: Sendable {
    let port: UInt16, received = Mutex(Data())
    private let descriptor: Int32
    /// - Parameter body: 收到请求头之后的这一段才断开。
    init(until body: Data) throws {
        let socket = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET); address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian   // 只绑回环，外面连不进来
        let isReady = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(socket, $0, size) == 0 && listen(socket, 1) == 0 && getsockname(socket, $0, &size) == 0 }
        }
        guard socket >= 0, isReady else { close(socket); throw POSIXError(.EADDRNOTAVAIL) }
        descriptor = socket; port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in
            let peer = accept(socket, nil, nil)
            guard peer >= 0 else { return }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while received.withLock({ $0.range(of: body) == nil }) {
                let count = read(peer, &buffer, buffer.count)
                if count <= 0 { break }
                received.withLock { $0 += buffer.prefix(count) }
            }
            close(peer)
        }
    }
    func stop() { close(descriptor) }
}

@Suite(.serialized) struct 系统网络出口 {
    private let transport = SystemTransport(protocols: [Stub.self])
    private func post(_ host: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://\(host)/v1")!)
        request.httpMethod = "POST"; request.httpBody = Data("正文".utf8)
        return request
    }
    private func text(_ reply: ExternalReply) async throws -> String { String(decoding: try await reply.body.reduce(into: Data()) { $0 += $1 }, as: UTF8.self) }

    @Test func 正文分段原样交回() async throws {
        let reply = try await transport.send(post("ok.invalid"))
        #expect(try await text(reply) == "一二" && reply.status == 200 && Stub.count("ok.invalid") == 1)
        #expect(try await transport.send(post("denied.invalid")).status == 401 && Stub.count("denied.invalid") == 1)
    }
    @Test(.timeLimit(.minutes(1))) func 重定向不跟随_新地址零请求() async throws {
        let reply = try await transport.send(post("redirect.invalid"))
        try await Task.sleep(for: .milliseconds(300))   // 跟随若发生，会晚于这份回应
        #expect(reply.status == 307 && Stub.count("redirect.invalid") == 1 && Stub.count("elsewhere.invalid") == 0)
    }
    @Test func 连接断开不重发() async throws {
        for host in ["lost.invalid", "half.invalid"] {   // 没有回应，或说到一半
            await #expect(throws: URLError.self) { try await text(try await transport.send(post(host))) }
            #expect(Stub.count(host) == 1)
        }
    }
    /// 等回复时断网，系统可能报「没有网络」「连不上」，对方却可能已经收到、已经计费。
    @Test(arguments: [URLError.Code.notConnectedToInternet, .cannotConnectToHost, .secureConnectionFailed, .networkConnectionLost])
    func 正文发出去之后断线算没收到回复_没发出去的照原样(code: URLError.Code) {
        #expect(SystemTransport.failure(URLError(code), sentBytes: 1) as? ExternalError == .noReply(mayCharge: true))
        #expect((SystemTransport.failure(URLError(code), sentBytes: 0) as? URLError)?.code == code)
        #expect((SystemTransport.failure(URLError(.cancelled), sentBytes: 1) as? URLError)?.code == .cancelled)
    }
    @Test(.timeLimit(.minutes(1))) func 真的连接上分得出发没发出去() async throws {
        let server = try Listener(until: Data("正文".utf8))
        var request = post("ok.invalid")
        request.url = URL(string: "http://127.0.0.1:\(server.port)/v1")
        await #expect(throws: ExternalError.noReply(mayCharge: true)) { try await SystemTransport().send(request) }
        #expect(server.received.withLock { $0.range(of: Data("正文".utf8)) != nil })
        server.stop()   // 端口关了，连都连不上
        do { _ = try await SystemTransport().send(request); Issue.record("不该连得上") } catch { #expect((error as? URLError)?.code == .cannotConnectToHost) }
    }
    @Test(.timeLimit(.minutes(1))) func 取消就断开() async throws {
        let request = post("hang.invalid"), sending = Task { [transport] in try await transport.send(request) }
        while Stub.count("hang.invalid") == 0 { try await Task.sleep(for: .milliseconds(1)) }
        sending.cancel()
        await #expect(throws: (any Error).self) { try await sending.value }
        while !Stub.stopped.withLock({ $0.contains("hang.invalid") }) { try await Task.sleep(for: .milliseconds(1)) }
        // 已经取消的任务，连一次都不发。
        let late = Task { [transport] in withUnsafeCurrentTask { $0?.cancel() }; return try await transport.send(request) }
        await #expect(throws: (any Error).self) { try await late.value }
        #expect(Stub.count("hang.invalid") == 1)
    }
    @Test(.timeLimit(.minutes(1))) func 读到一半不读了也断开() async throws {
        let reply = try await transport.send(post("endless.invalid"))
        for try await _ in reply.body { break }
        reply.close(); reply.close()
        while !Stub.stopped.withLock({ $0.contains("endless.invalid") }) { try await Task.sleep(for: .milliseconds(1)) }
    }
    /// 真的发送边界接真的网络出口：界面已报告停止，对方就不能还在发。
    @MainActor @Test(.timeLimit(.minutes(1))) func 返回途中原文改了就断开() async throws {
        let service = ServiceConfiguration(id: "s", name: "模型", kind: "x", purpose: .translate, endpoint: try ServiceEndpoint("https://center.invalid"))
        let ledger = Ledger(), source = ContentSource()
        let client = ExternalCenter(directory: FakeServices(service), transport: transport, reviewer: FakeReviewer(), log: { _ in }).client(for: ledger.host)
        let call = ExternalCall(Counter(), input: (), service: "s", following: source.current)
        guard case .approved(let approval) = try await client.confirm(call) else { Issue.record("应当得到确认"); return }
        await #expect(throws: ExternalError.stale) { try await client.send(call, approval: approval) { if $0 == 3 { source.advance() } } }
        while !Stub.stopped.withLock({ $0.contains("center.invalid") }) { try await Task.sleep(for: .milliseconds(1)) }
    }
}
/// 每段都交出一个数。
private struct Counter: ExternalAdapter {
    struct Reader: ResponseReader {
        private var count = 0
        mutating func receive(_ data: Data) throws(ExternalError) -> Int? { count += 1; return count }
        mutating func finish() throws(ExternalError) -> Int { count }
    }
    func draft(_ input: Void, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft { RequestDraft(content: .text("原文")) }
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication { Authentication() }
    func reader() -> Reader { Reader() }
}

/// 核查没有第二条联网的路（A39）。适配器与组件写在哪个目录都查得到。按写法查，拦的是顺手写错，拦不住存心绕开的。
@Suite struct 只有一个网络出口 {
    private let networking = [
        /\b(?:URLSession|NSURLConnection|URLDownload|NWConnection|NWListener|CFStreamCreatePair\w*|CFHTTP\w+|CFSocket\w*|WKWebView|getaddrinfo)\b/,
        /\bimport\s+(?:Network|WebKit|CFNetwork)\b/,
        /\b(?:AsyncImage|AVPlayer|AVPlayerItem|AVQueuePlayer|AVAsset|AVURLAsset|resourceBytes)\b/,
        /\bfor\s+try\s+await\b.*\.lines\b|[uU][rR][lL]\w*\)?\.lines\b/,
        /\b(?:Process|NSTask|posix_spawnp?)\b/,   // 另起进程，比如 curl
    ].map { $0.wordBoundaryKind(.simple) }   // 默认的词边界不在点号处断开，会漏掉 URLSession.shared
    /// 地址是本地还是远端看不出来，所以按文件放行。
    private let reading = /(?:\b[A-Z]\w*|\.init)\(contentsOf\w*:/.wordBoundaryKind(.simple)
    /// 只读本地文件的。新增前先确认地址不可能是远端。
    private let readsFiles: Set = ["SystemImageFiles.swift"]
    /// 只碰本地视频的两个文件，各放行这几处原样的写法，别的照查。打开的一处收不进网址，也不跟影片里写的外部引用；播放的一处只收从那里打开的资源。
    private let playing = [
        "Record/Common/LocalVideo.swift": ["public var asset: AVURLAsset {", "AVURLAsset(url: url, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])"],
        "Record/Common/PlaybackBar.swift": ["public let player: AVPlayer\n", "public init(_ player: AVPlayer) {", "AVPlayer(playerItem: AVPlayerItem(asset: video.asset))", "AVPlayerItem.didPlayToEndTimeNotification"],
    ]
    private func isNetworking(_ text: String, in path: String = "") -> Bool {
        let rest = playing.first { path.hasSuffix("/" + $0.key) }?.value.reduce(text) { $0.replacing($1, with: "") } ?? text
        return networking.contains { rest.contains($0) }
    }

    @Test func 别处不得自行联网() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources")
        let app = sources.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "App")
        var files = 0, found: [String] = [], local: Set<String> = []
        for root in [sources, app] {
            for case let file as URL in FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)! where file.pathExtension == "swift" {
                files += 1
                let text = try String(contentsOf: file, encoding: .utf8)
                if isNetworking(text, in: file.path) { found.append(file.lastPathComponent) }
                if text.contains(reading) { local.insert(file.lastPathComponent) }
            }
        }
        #expect(files > 50 && found == ["Transport.swift"] && local.subtracting(readsFiles).isEmpty, "\(found) \(local)")
    }
    @Test func 本地视频只放行两处_同一文件里别的联网写法仍要报() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/Plugins")
        for (name, allowed) in playing {
            let path = sources.appending(path: name).path, text = try String(contentsOfFile: path, encoding: .utf8)
            #expect(allowed.allSatisfy(text.contains) && isNetworking(text), "\(name) 里已经没有这处写法，放行要一起删")
            #expect(!isNetworking(text, in: path) && isNetworking(text, in: "/别处/\(path.split(separator: "/").last!)"))
            for line in ["AVPlayer(url: url)", "AVPlayer.init(url: url)", "AVPlayerItem(url: url)", "AVPlayer(playerItem: AVPlayerItem(asset: AVURLAsset(url: url)))", "AVURLAsset(url: url)", "AVURLAsset(url: url, options: nil)",
                         "AVQueuePlayer(items: [])", "URLSession.shared.data(from: url)", "url.resourceBytes", "import Network"] { #expect(isNetworking(text + line, in: path), "\(name)：\(line)") }
        }
    }
    @Test func 常见的联网写法都认得_日常写法不误报() {
        for line in ["URLSession.shared.data(from: url)", "import WebKit", "AsyncImage(url: url)", "AVPlayer(url: url)", "for try await line in address.lines {", "url.lines", "url.resourceBytes",
                     "let curl = Process()"] { #expect(isNetworking(line), "\(line)") }
        for line in ["try Data(contentsOf: url)", "try String(contentsOf: url, encoding: .utf8)", "NSImage(contentsOf: url)", "let data: Data = try .init(contentsOf: url)", "NSDictionary(contentsOfURL: url)"] {
            #expect(line.contains(reading), "\(line)")
        }
        for line in ["case .lines(let lines): rows = lines", "ProcessInfo.processInfo", "list.append(contentsOf: more)", "text.lines", "AVAudioPlayer(data: data)"] {
            #expect(!isNetworking(line) && !line.contains(reading), "\(line)")
        }
    }
}
