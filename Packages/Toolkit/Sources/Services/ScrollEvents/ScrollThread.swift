@preconcurrency import CoreFoundation
import Foundation
import Synchronization

/// 一条专用的滚动线程，连同它的运行循环。只跑一次：退出后要重开就再造一个。
/// 上面做的每一件事都经过 `perform`，看护从外面读 `busySince` 就知道它是不是卡住了。
final class ScrollThread: Sendable {
    /// 留话。`source` 在线程进了运行循环才有，之前留的话进去以后照样会办。
    private struct Mail { var jobs: [@Sendable () -> Void] = []; var loop: CFRunLoop?, source: CFRunLoopSource? }
    private let mail = Mutex(Mail()), since = Atomic<UInt64>(0), isLeaving = Atomic(false), exit = DispatchSemaphore(value: 0)
    private let time: any ScrollTime
    init(time: any ScrollTime) { self.time = time }

    /// - Parameter body: 整条线程要做的事，其中自己调用一次 `run()`。它持有的东西到线程退出才放掉。
    func start(_ body: @escaping @Sendable () -> Void) {
        let thread = Thread { [self] in
            autoreleasepool(invoking: body)
            exit.signal()
        }
        thread.name = "local.popdo.scroll"
        thread.qualityOfService = .userInteractive
        thread.start()
    }
    /// 等它退出，只有一方可以等。不要在主线程上等。
    func waitForExit(_ limit: DispatchTimeInterval) -> Bool { exit.wait(timeout: .now() + limit) == .success }

    // MARK: 任何线程

    /// 手上这件事是什么时候开始的；闲着时为 nil。
    var busySince: UInt64? { let value = since.load(ordering: .acquiring); return value == 0 ? nil : value }
    /// 留一句话，由滚动线程去办，不等它。
    func post(_ job: @escaping @Sendable () -> Void) {
        let (loop, source) = mail.withLock { mail in
            mail.jobs.append(job)
            return (mail.loop, mail.source)
        }
        guard let loop, let source else { return }
        CFRunLoopSourceSignal(source)
        CFRunLoopWakeUp(loop)
    }
    /// 让它离开运行循环。重复调用无害。
    func leave() {
        if !isLeaving.exchange(true, ordering: .acquiringAndReleasing) { post { CFRunLoopStop(CFRunLoopGetCurrent()) } }
    }

    // MARK: 只在这条线程上

    /// 做一件事，进出打点。不嵌套。
    /// - Parameter timings: 给了就把这一次的耗时记进去。
    func perform<Value>(timings: ScrollTimings? = nil, _ work: () -> Value) -> Value {
        let start = time.now()
        since.store(max(start, 1), ordering: .releasing)
        defer {
            since.store(0, ordering: .releasing)
            timings?.record(time.now() &- start)
        }
        return autoreleasepool(invoking: work)
    }
    /// 一次性的定时器，到点按一件事算。要撤就 `CFRunLoopTimerInvalidate`。
    @discardableResult func after(_ seconds: Double, _ body: @escaping () -> Void) -> CFRunLoopTimer? {
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + seconds, 0, 0, 0) { [unowned self] _ in perform(body) }
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .commonModes)
        return timer
    }
    /// 跑到有人叫 `leave()` 为止。
    func run() {
        // 有这个来源在，运行循环就不会因为没事可等而自己退出。它不留住 self：线程的闭包已经留着，出来之前也先失效。
        var context = CFRunLoopSourceContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        context.perform = { Unmanaged<ScrollThread>.fromOpaque($0!).takeUnretainedValue().drain() }
        let loop = CFRunLoopGetCurrent(), source = CFRunLoopSourceCreate(nil, 0, &context)
        CFRunLoopAddSource(loop, source, .commonModes)
        mail.withLock { $0.loop = loop; $0.source = source }
        CFRunLoopSourceSignal(source)   // 进来之前留的话
        CFRunLoopRun()
        mail.withLock { $0 = Mail() }
        CFRunLoopSourceInvalidate(source)
    }
    private func drain() {
        let jobs = mail.withLock { mail in defer { mail.jobs = [] }; return mail.jobs }
        for job in jobs { perform(job) }
    }
}
