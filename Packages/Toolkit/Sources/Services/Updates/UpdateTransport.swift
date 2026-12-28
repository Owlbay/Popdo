import Foundation
import Synchronization

/// 更新专用的网络出口。`ExternalRequests` 的那一份故意不跟随跳转，GitHub 的附件却一定会跳，所以另写。
public protocol UpdateTransport: Sendable {
    /// 读一个地址，正文分段交给 `receive`，次序不乱。`receive` 抛错就断开，并把那个错误抛出来。
    /// Task 取消时立刻断开。返回或抛出之后不再调用 `receive`。
    /// - Parameters:
    ///   - limit: 正文最多这么多字节，超过就断开。
    ///   - waitsForNetwork: 没有网络时先等着，连上了再读，等不到就抛错；不等的马上抛错。
    func get(_ url: URL, limit: Int, waitsForNetwork: Bool, receive: @escaping @Sendable (Data) throws -> Void) async throws
}

public final class GitHubTransport: UpdateTransport {
    static let maximumRedirects = 5
    private let protocols: [AnyClass], longestWait: TimeInterval
    public convenience init() { self.init(protocols: []) }
    /// - Parameters:
    ///   - protocols: 测试用来接管请求，此时不碰网络。
    ///   - longestWait: 等网络的那种，从开始等到读完一共这么多秒（规格第 3 节）。
    init(protocols: [AnyClass], longestWait: TimeInterval = 120) { self.protocols = protocols; self.longestWait = longestWait }

    /// 能不能去这个地址，跳转后的每一站也都要过。
    static func allows(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: true), parts.scheme?.lowercased() == "https", parts.port == nil || parts.port == 443,
              parts.user == nil, parts.password == nil, let host = parts.percentEncodedHost?.lowercased() else { return false }
        // 转义过的主机名解开后可能是另一个，只认本来的写法。
        guard host.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }), !host.hasPrefix(".") else { return false }
        return host == "api.github.com" || host == "github.com" || host.hasSuffix(".githubusercontent.com")
    }
    /// 系统默认会带上应用的构建号、系统版本与用户的语言，都换成固定的。GitHub 要求必须有 `User-Agent`。
    static func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Popdo", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        if url.host() == "api.github.com" { request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept") }
        return request
    }

    func configuration(waitsForNetwork: Bool) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        // 等多久由 resource 那个超时管，它从一开始就计时；请求自己的 30 秒只管连上以后多久没有动静。
        configuration.waitsForConnectivity = waitsForNetwork
        configuration.timeoutIntervalForResource = waitsForNetwork ? longestWait : 3600
        if !protocols.isEmpty { configuration.protocolClasses = protocols }
        return configuration
    }

    public func get(_ url: URL, limit: Int, waitsForNetwork: Bool, receive: @escaping @Sendable (Data) throws -> Void) async throws {
        try Task.checkCancellation()
        guard Self.allows(url) else { throw UpdateError.blockedAddress }
        // 每次一个会话，用完就拆：空闲时什么都不留。
        let receiver = Receiver(limit: limit, receive: receive), session = URLSession(configuration: configuration(waitsForNetwork: waitsForNetwork), delegate: receiver, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: Self.request(for: url))
        do { try await withTaskCancellationHandler { try await receiver.run(task) } onCancel: { task.cancel() } } catch {
            try Task.checkCancellation()   // 系统报的是 URLError.cancelled，换成一种说法
            throw error
        }
    }

    /// 回调都在会话自己的串行队列上，所以边收边写不占主线程，也不会乱序。
    private final class Receiver: NSObject, URLSessionDataDelegate, Sendable {
        private struct State { var redirects = 0, count = 0, failure: (any Error)?, waiting: CheckedContinuation<Void, any Error>?, end: Result<Void, any Error>? }
        private let state = Mutex(State()), limit: Int, receive: @Sendable (Data) throws -> Void
        init(limit: Int, receive: @escaping @Sendable (Data) throws -> Void) { self.limit = limit; self.receive = receive }

        /// 等到最后一个回调才返回，取消时也一样：调用方随后就要关文件、删文件。
        func run(_ task: URLSessionDataTask) async throws {
            try await withCheckedThrowingContinuation { waiting in
                let end = state.withLock { state in
                    if state.end == nil { state.waiting = waiting }
                    return state.end
                }
                if let end { waiting.resume(with: end) } else { task.resume() }
            }
        }
        /// 自己断开的，记下原因：系统随后只会报「已取消」。
        private func stop(_ task: URLSessionTask, _ reason: any Error) {
            state.withLock { if $0.failure == nil { $0.failure = reason } }
            task.cancel()
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            let count = state.withLock { $0.redirects += 1; return $0.redirects }
            guard let url = request.url, GitHubTransport.allows(url) else { stop(task, UpdateError.blockedAddress); return completionHandler(nil) }
            guard count <= GitHubTransport.maximumRedirects else { stop(task, UpdateError.tooManyRedirects); return completionHandler(nil) }
            completionHandler(GitHubTransport.request(for: url))
        }
        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status != 200 { stop(dataTask, UpdateError.status(status)); return completionHandler(.cancel) }
            if response.expectedContentLength > Int64(limit) { stop(dataTask, UpdateError.tooLarge); return completionHandler(.cancel) }
            completionHandler(.allow)
        }
        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            let count = state.withLock { state -> Int? in
                guard state.failure == nil else { return nil }   // 断开之前已经排着队的
                state.count += data.count
                return state.count
            }
            guard let count else { return }
            guard count <= limit else { return stop(dataTask, UpdateError.tooLarge) }
            do { try receive(data) } catch { stop(dataTask, error) }
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            let (waiting, end) = state.withLock { state in
                let end: Result<Void, any Error> = (state.failure ?? error).map { .failure($0) } ?? .success(())
                state.end = end
                defer { state.waiting = nil }
                return (state.waiting, end)
            }
            waiting?.resume(with: end)
        }
        /// 证书照系统规则验；别的质询不应答，免得系统拿钥匙串里的登录信息去试。
        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust ? (.performDefaultHandling, nil) : (.rejectProtectionSpace, nil)
        }
    }
}
