import Foundation
import Synchronization

/// 把一份请求送出去恰好一次。全应用只有 `SystemTransport` 碰网络，测试换成替身。
public protocol ExternalTransport: Sendable {
    /// 收到响应头即返回，正文随后分段到达。不跟随重定向，不重试，不应答登录质询：3xx、401 都原样交回。
    /// Task 取消时立刻断开。正文已经发出去、响应头没到就断了，抛 `ExternalError.noReply`；其余抛系统的错误。
    func send(_ request: URLRequest) async throws -> ExternalReply
}
public struct ExternalReply: Sendable {
    public var status: Int
    public var body: AsyncThrowingStream<Data, any Error>
    /// 断开连接。收的一方无论怎样退出都要调用：只是不再读 `body`，对方会一直发下去。可以重复调用。
    public var close: @Sendable () -> Void
    public init(status: Int, body: AsyncThrowingStream<Data, any Error>, close: @escaping @Sendable () -> Void) { self.status = status; self.body = body; self.close = close }
}

public final class SystemTransport: ExternalTransport {
    private let protocols: [AnyClass]
    public convenience init() { self.init(protocols: []) }
    /// - Parameter protocols: 测试用来接管请求，此时不碰网络。
    init(protocols: [AnyClass]) { self.protocols = protocols }

    public func send(_ request: URLRequest) async throws -> ExternalReply {
        try Task.checkCancellation()
        let receiver = Receiver()
        // 每次一个会话：不留 cookie、缓存与登录信息，也没有可复用的连接，系统因此不会替我们在断开的旧连接上重发。
        let session = URLSession(configuration: configuration(for: request), delegate: receiver, delegateQueue: nil)
        let task = session.dataTask(with: request)
        receiver.onEnd = { session.invalidateAndCancel() }
        return try await withTaskCancellationHandler {
            try await receiver.start(task)
        } onCancel: { session.invalidateAndCancel() }
    }
    private func configuration(for request: URLRequest) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = request.timeoutInterval
        configuration.timeoutIntervalForResource = 600
        // 本机地址走明文，不能交给系统代理转出去。
        if request.url?.scheme == "http" { configuration.connectionProxyDictionary = [:] }
        if !protocols.isEmpty { configuration.protocolClasses = protocols }
        return configuration
    }

    /// 等响应头时断网，系统也会报「没有网络」「连不上」，与根本没连上时一样；只有看正文发没发出去才分得开。自己取消的照旧。
    static func failure(_ error: any Error, sentBytes: Int64) -> any Error {
        sentBytes > 0 && (error as? URLError)?.code != .cancelled ? ExternalError.noReply(mayCharge: true) : error   // 收不收费由出口改写
    }

    private final class Receiver: NSObject, URLSessionDataDelegate, Sendable {
        private enum Head { case idle, waiting(CheckedContinuation<ExternalReply, any Error>), done }
        private let head = Mutex(Head.idle), ending = Mutex<@Sendable () -> Void>({})
        private let body: AsyncThrowingStream<Data, any Error>, feed: AsyncThrowingStream<Data, any Error>.Continuation
        var onEnd: @Sendable () -> Void {
            get { ending.withLock { $0 } }
            set { ending.withLock { $0 = newValue }; feed.onTermination = { _ in newValue() } }
        }
        override init() { (body, feed) = AsyncThrowingStream.makeStream() }

        func start(_ task: URLSessionDataTask) async throws -> ExternalReply {
            try await withCheckedThrowingContinuation { waiting in
                head.withLock { $0 = .waiting(waiting) }
                task.resume()
            }
        }
        private func answer(_ result: Result<ExternalReply, any Error>) {
            let waiting = head.withLock { head -> CheckedContinuation<ExternalReply, any Error>? in
                defer { head = .done }
                if case .waiting(let waiting) = head { return waiting }
                return nil
            }
            waiting?.resume(with: result)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
            guard let response = response as? HTTPURLResponse else { return .cancel }
            answer(.success(ExternalReply(status: response.statusCode, body: body, close: onEnd)))
            return .allow
        }
        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) { feed.yield(data) }
        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            answer(.failure(SystemTransport.failure(error ?? URLError(.badServerResponse), sentBytes: task.countOfBytesSent)))
            feed.finish(throwing: error)
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            // 当场了结，不等对方把这份回应说完。
            answer(.success(ExternalReply(status: response.statusCode, body: body, close: onEnd)))
            feed.finish()
            task.cancel()
            return nil
        }
        /// 证书照系统规则验；其余质询若应答，系统会带着钥匙串里的登录信息把同一份内容再发一次。
        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust ? (.performDefaultHandling, nil) : (.rejectProtectionSpace, nil)
        }
    }
}
