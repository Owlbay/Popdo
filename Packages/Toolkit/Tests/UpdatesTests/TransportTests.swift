import Foundation
import Synchronization
import Testing
@testable import Updates

/// 接管 URLSession 的请求，不碰网络。照路径的第一段演一种情况。
private final class Stub: URLProtocol, @unchecked Sendable {
    static let seen = Mutex<[URLRequest]>([]), stopped = Mutex<Set<String>>([])
    static func requests(_ mark: String) -> [URLRequest] { seen.withLock { $0.filter { $0.url?.query() == mark } } }
    private let isStopped = Mutex(false)
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    private func reply(_ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse { HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)! }
    private func go(to address: String) {
        client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: address)!), redirectResponse: reply(302, ["Location": address]))
    }
    override func startLoading() {
        guard let url = request.url, let mark = url.query() else { return }
        Self.seen.withLock { $0.append(request) }
        let steps = url.path().split(separator: "/").map(String.init), argument = steps.count > 1 ? steps[1] : ""
        switch steps.first {
        case "hops":   // 还要跳几次
            if let left = Int(argument), left > 0 { return go(to: "https://github.com/hops/\(left - 1)?\(mark)") }
            fallthrough
        case "ok":
            client?.urlProtocol(self, didReceive: reply(200), cacheStoragePolicy: .notAllowed)
            for piece in ["一", "二", "三"] { client?.urlProtocol(self, didLoad: Data(piece.utf8)) }
            client?.urlProtocolDidFinishLoading(self)
        case "to": go(to: String(decoding: Data(base64Encoded: argument)!, as: UTF8.self) + "?\(mark)")
        case "status":
            client?.urlProtocol(self, didReceive: reply(Int(argument)!), cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("出错的网页".utf8)); client?.urlProtocolDidFinishLoading(self)
        case "long":
            client?.urlProtocol(self, didReceive: reply(200, ["Content-Length": "1000000"]), cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(count: 1000))   // 正文太少时，系统会等着认格式，不交出响应头
        case "endless":
            client?.urlProtocol(self, didReceive: reply(200), cacheStoragePolicy: .notAllowed)
            Thread.detachNewThread { [self] in
                while !isStopped.withLock({ $0 }) { client?.urlProtocol(self, didLoad: Data(count: 100)); Thread.sleep(forTimeInterval: 0.002) }
            }
        case "lost": client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        default: break   // 一直不回话
        }
    }
    override func stopLoading() { isStopped.withLock { $0 = true }; if let mark = request.url?.query() { Self.stopped.withLock { _ = $0.insert(mark) } } }
}

@Suite(.timeLimit(.minutes(1))) struct 更新的网络出口 {
    private let transport = GitHubTransport(protocols: [Stub.self]), mark = UUID().uuidString
    private final class Received: Sendable { let data = Mutex(Data()) }
    private func get(_ path: String, limit: Int = 1000, waitsForNetwork: Bool = false) async throws -> Data {
        let received = Received()
        try await transport.get(URL(string: "https://github.com/\(path)?\(mark)")!, limit: limit, waitsForNetwork: waitsForNetwork) { data in received.data.withLock { $0 += data } }
        return received.data.withLock { $0 }
    }

    @Test(arguments: ["https://api.github.com/repos", "https://github.com/a", "https://GitHub.com/a", "https://github.com:443/a", "https://release-assets.githubusercontent.com/a", "https://a.b.githubusercontent.com/"])
    func 名单里的能去(address: String) throws { #expect(GitHubTransport.allows(try #require(URL(string: address)))) }
    @Test(arguments: ["http://github.com/a", "ftp://github.com/a", "file:///etc/hosts", "https://evilgithub.com/", "https://github.com.evil.com/", "https://githubusercontent.com.evil.com/", "https://evilgithubusercontent.com/",
                      "https://githubusercontent.com/", "https://.githubusercontent.com/", "https://www.github.com/", "https://gist.github.com/", "https://github.com:8443/a", "https://github.com:80/a", "https://user@github.com/",
                      "https://user:pass@github.com/", "https://github.com@evil.com/", "https://github.com./", "https://evil.com%2f.githubusercontent.com/", "https://evil.com%23.githubusercontent.com/", "https://127.0.0.1/", "https:///a"])
    func 名单外的都不能去(address: String) { if let url = URL(string: address) { #expect(!GitHubTransport.allows(url)) } }

    @Test func 一开始就不对的地址零请求() async throws {
        await #expect(throws: UpdateError.blockedAddress) { try await transport.get(URL(string: "https://evil.com/ok?\(mark)")!, limit: 10, waitsForNetwork: false) { _ in } }
        #expect(Stub.requests(mark).isEmpty)
    }
    @Test func 正文分段按次序交出() async throws { #expect(try await get("ok") == Data("一二三".utf8)) }
    @Test func 跳五次可以_第六次停() async throws {
        #expect(try await get("hops/5") == Data("一二三".utf8) && Stub.requests(mark).count == 6)
        let other = Self()
        await #expect(throws: UpdateError.tooManyRedirects) { try await other.get("hops/6") }
        #expect(Stub.requests(other.mark).count == 6)
    }
    @Test(arguments: ["https://evil.com/ok", "http://github.com/ok", "https://evilgithub.com/ok", "https://githubusercontent.com.evil.com/ok", "https://github.com:8443/ok", "https://a:b@github.com/ok"])
    func 跳到名单外或明文就停_新地址零请求(address: String) async throws {
        await #expect(throws: UpdateError.blockedAddress) { try await get("to/" + Data(address.utf8).base64EncodedString()) }
        try await Task.sleep(for: .milliseconds(100))   // 跟随若发生，会晚一点
        #expect(Stub.requests(mark).count == 1)
    }
    @Test func 跳到附件的主机可以() async throws {
        #expect(try await get("to/" + Data("https://release-assets.githubusercontent.com/ok".utf8).base64EncodedString()) == Data("一二三".utf8))
    }
    @Test func 正文超过上限就断开() async throws {
        #expect(try await get("ok", limit: 9).count == 9)
        await #expect(throws: UpdateError.tooLarge) { try await get("ok", limit: 8) }
        let other = Self(), long = Self()
        await #expect(throws: UpdateError.tooLarge) { try await other.get("endless") }
        await #expect(throws: UpdateError.tooLarge) { try await long.get("long") }   // 头里就写着太长，不等正文
        #expect(await waits { Stub.stopped.withLock { $0.contains(other.mark) && $0.contains(long.mark) } })
    }
    @Test func 不是200的不交正文() async throws {
        for status in [204, 304, 403, 404, 429, 500] { await #expect(throws: UpdateError.status(status)) { try await get("status/\(status)") } }
    }
    @Test func 断线照系统的错误抛_写不进去就断开() async throws {
        await #expect(throws: URLError(.networkConnectionLost)) { do { _ = try await get("lost") } catch let error as URLError { throw URLError(error.code) } }
        await #expect(throws: CocoaError(.fileWriteOutOfSpace)) { try await transport.get(URL(string: "https://github.com/endless?\(mark)")!, limit: 1_000_000, waitsForNetwork: false) { _ in throw CocoaError(.fileWriteOutOfSpace) } }
        #expect(await waits { Stub.stopped.withLock { $0.contains(mark) } })
    }
    @Test(arguments: ["hang", "endless"]) func 取消就断开_此后不再收到(path: String) async throws {
        let received = Received(), url = URL(string: "https://github.com/\(path)?\(mark)")!
        let task = Task { [transport] in try await transport.get(url, limit: .max, waitsForNetwork: false) { data in received.data.withLock { $0 += data } } }
        #expect(await waits { !Stub.requests(mark).isEmpty && (path == "hang" || received.data.withLock { !$0.isEmpty }) })
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        let count = received.data.withLock { $0.count }
        #expect(await waits { Stub.stopped.withLock { $0.contains(mark) } })
        try await Task.sleep(for: .milliseconds(30))
        #expect(received.data.withLock { $0.count } == count)
    }
    @Test func 还没开始就取消的_一次都不发() async throws {
        let task = Task { [self] in withUnsafeCurrentTask { $0?.cancel() }; _ = try await get("ok") }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(Stub.requests(mark).isEmpty)
    }
    // MARK: 等网络

    @Test func 只有等的那种等_至多两分钟() async throws {
        let waiting = GitHubTransport().configuration(waitsForNetwork: true), other = GitHubTransport().configuration(waitsForNetwork: false)
        #expect(waiting.waitsForConnectivity && waiting.timeoutIntervalForResource == 120)
        #expect(!other.waitsForConnectivity && other.timeoutIntervalForResource == 3600)
        for one in [waiting, other] { #expect(one.urlCache == nil && one.httpCookieStorage == nil && one.urlCredentialStorage == nil && !one.httpShouldSetCookies) }
        #expect(try await get("ok", waitsForNetwork: true) == Data("一二三".utf8))
    }
    /// 会话还在，就还拿着 `receive`，也就还拿着这一份。
    private func isGone(_ received: () -> Received?) async -> Bool { for _ in 0..<5000 where received() != nil { try? await Task.sleep(for: .milliseconds(1)) }; return received() == nil }
    @Test func 等到时限就算失败_不留会话() async throws {
        let transport = GitHubTransport(protocols: [Stub.self], longestWait: 0.3), url = URL(string: "https://github.com/hang?\(mark)")!, start = ContinuousClock.now
        weak var kept: Received?
        do {
            let received = Received()
            kept = received
            await #expect(throws: URLError.self) { try await transport.get(url, limit: 10, waitsForNetwork: true) { data in received.data.withLock { $0 += data } } }
        }
        let spent = ContinuousClock.now - start
        #expect(spent >= .seconds(0.3) && spent < .seconds(20), "\(spent)")   // 不是请求自己的 30 秒
        #expect(await waits { Stub.stopped.withLock { $0.contains(mark) } })
        #expect(await isGone { kept })
    }
    @Test func 等的时候取消_马上断开_不留会话() async throws {
        weak var kept: Received?
        let start = ContinuousClock.now
        do {
            let received = Received(), url = URL(string: "https://github.com/hang?\(mark)")!
            kept = received
            let task = Task { [transport] in try await transport.get(url, limit: 10, waitsForNetwork: true) { data in received.data.withLock { $0 += data } } }
            #expect(await waits { !Stub.requests(mark).isEmpty })
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
        }
        #expect(await isGone { kept } && ContinuousClock.now - start < .seconds(20))
        #expect(await waits { Stub.stopped.withLock { $0.contains(mark) } })   // 系统报完取消才在别的线程上断开
    }

    @Test func 请求不带版本_系统与语言() async throws {
        _ = try await get("hops/1")
        let requests = Stub.requests(mark)
        #expect(requests.count == 2)
        for request in requests + [GitHubTransport.request(for: UpdateRepository.popdo.list)] {
            let headers = request.allHTTPHeaderFields ?? [:]
            #expect(headers["User-Agent"] == "Popdo" && headers["Accept-Language"] == "en")
            #expect(Set(headers.keys).isSubset(of: ["User-Agent", "Accept-Language", "Accept", "Accept-Encoding"]), "\(headers)")
        }
        #expect(UpdateRepository.popdo.list.query() == nil && GitHubTransport.allows(UpdateRepository.popdo.list))
    }
}
