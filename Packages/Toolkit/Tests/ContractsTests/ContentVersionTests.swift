import Contracts
import Foundation
import Synchronization
import Testing
import ToolkitTestSupport

@MainActor @Suite struct 内容版本 {
    enum Step: Sendable { case change, close }
    struct Case: Sendable, CustomTestStringConvertible {
        let testDescription: String, steps: [Step], isCurrent: Bool, isClosed: Bool, isOutdated: Bool
    }
    nonisolated static let cases = [
        Case(testDescription: "没动过", steps: [], isCurrent: true, isClosed: false, isOutdated: false),
        Case(testDescription: "改过", steps: [.change], isCurrent: false, isClosed: false, isOutdated: true),
        Case(testDescription: "改过再关", steps: [.change, .close], isCurrent: false, isClosed: true, isOutdated: true),
        Case(testDescription: "只是关了", steps: [.close], isCurrent: false, isClosed: true, isOutdated: false),
        Case(testDescription: "关了再改", steps: [.close, .change], isCurrent: false, isClosed: true, isOutdated: false),
    ]

    @Test(arguments: cases) func 改与关的各种先后(_ item: Case) {
        let source = ContentSource(), version = source.current
        var told = 0
        let token = version.onOutdated { told += 1 }
        for step in item.steps { switch step { case .change: source.advance(); case .close: source.close() } }
        #expect(version.isCurrent == item.isCurrent && version.isClosed == item.isClosed && version.isOutdated == item.isOutdated)
        #expect(told == (item.isOutdated ? 1 : 0) && token.isActive)
        // 事后才来订阅的，结论相同。
        var late = 0
        let after = version.onOutdated { late += 1 }
        #expect(late == told && after.isActive)
    }

    @Test func 只有改之前的那几版算改过_相等与同源照旧() {
        let source = ContentSource(), first = source.current, second = source.advance()
        #expect(first.isOutdated && second.isCurrent && !second.isOutdated && second == source.current && first != second)
        source.close()
        #expect(first.isOutdated && !second.isOutdated && !second.isCurrent)
        let closed = source.current
        #expect(source.advance() == closed && closed != second && !closed.isCurrent && closed.isClosed && !closed.isOutdated)
        #expect(closed.sharesSource(with: first) && Set([first, second, closed, source.current]).count == 3)
    }

    @Test func 改过当场通知_只通知一次_再改要另外订阅() {
        let source = ContentSource(), first = source.current
        var told: [String] = []
        let old = first.onOutdated { told.append(first.isOutdated ? "旧" : "太早") }
        let second = source.advance()
        #expect(told == ["旧"])                                           // advance 返回之前就到了
        let new = second.onOutdated { told.append("新") }
        #expect(told == ["旧"])
        source.advance(); source.advance(); source.close()
        #expect(told == ["旧", "新"] && old.isActive && new.isActive)
    }

    @Test func 凭据结束后不再通知_互相取消只到一份() {
        let source = ContentSource()
        var told = 0
        let dropped = source.current.onOutdated { told += 1 }
        dropped.cancel()
        _ = source.current.onOutdated { told += 1 }                     // 凭据没留住，等于没订阅
        source.advance()
        #expect(told == 0)
        for _ in 0..<20 {   // 先后次序不定，不论谁先都只该通知一份
            var count = 0, first: Subscription?, second: Subscription?
            first = source.current.onOutdated { count += 1; second?.cancel() }
            second = source.current.onOutdated { count += 1; first?.cancel() }
            source.advance()
            #expect(count == 1)
            (first, second) = (nil, nil)
        }
    }

    @Test func 通知里再改来源_再订阅_都不卡住() {
        let source = ContentSource()
        var told = 0, next: Subscription?
        let token = source.current.onOutdated {
            source.advance()
            next = source.current.onOutdated { told += 1 }
        }
        let mine = source.advance()
        #expect(mine.isOutdated && told == 0 && token.isActive)          // 拿到的是自己这次的版本，不是通知里又改出来的
        source.advance()
        #expect(told == 1 && next?.isActive == true)
    }

    /// 订阅者、来源互不留住对方：取消、来源关闭、通知过之后，闭包都已放掉。
    @Test(arguments: ["取消", "关闭", "改过"]) func 不留引用(_ way: String) {
        final class Mark: Sendable {}
        let source = ContentSource()
        weak var held: Mark?
        let token = { let mark = Mark(); held = mark; return source.current.onOutdated { _ = mark } }()
        #expect(held != nil)
        switch way { case "取消": token.cancel(); case "关闭": source.close(); default: source.advance() }
        #expect(held == nil)
        if way != "取消" { #expect(token.isActive) }
    }
    @Test func 凭据不留住来源() {
        weak var held: ContentSource?
        let token = { let source = ContentSource(); held = source; return source.current.onOutdated {} }()
        #expect(held == nil && token.isActive)
    }
    @Test(arguments: [true, false]) func 闭包里握着同一来源的另一份凭据_放掉时不崩(_ closes: Bool) {
        let source = ContentSource()
        var told = 0
        let token = { let inner = source.current.onOutdated { told += 1 }; return source.current.onOutdated { _ = inner } }()
        if closes { source.close() } else { token.cancel(); source.advance() }
        #expect(told == 0)
    }

    @Test func 在后台改_仍在主线程通知() async {
        let source = ContentSource(), version = source.current
        var told = 0
        let token = version.onOutdated { #expect(Thread.isMainThread); told += 1 }
        await Task.detached { _ = source.advance() }.value
        #expect(version.isOutdated)
        #expect(await eventually { told == 1 } && token.isActive)
        let body: @MainActor @Sendable () -> Void = { #expect(Thread.isMainThread); told += 1 }
        let late = await Task.detached { version.onOutdated(body) }.value
        #expect(await eventually { told == 2 } && late.isActive)
    }
    @Test func 后台改过_通知还排着就取消_不再通知() async {
        let source = ContentSource(), queued = DispatchSemaphore(value: 0)
        var told = 0, passed = false
        let token = source.current.onOutdated { told += 1 }
        let mark = source.current.onOutdated { passed = true }
        Thread.detachNewThread { source.advance(); queued.signal() }
        Self.block(on: queued)                                              // 主线程一直没让出，通知还排着
        #expect(!passed)
        token.cancel()
        #expect(await eventually { passed } && told == 0 && mark.isActive)
    }
    private static func block(on queued: DispatchSemaphore) { queued.wait() }

    @Test func 同时改与关_结论前后一致() async {
        for _ in 0..<100 {
            let source = ContentSource(), first = source.current, told = Mutex(0)
            let token = first.onOutdated { told.withLock { $0 += 1 } }
            let made = await withTaskGroup(of: [ContentVersion].self) { group in
                for _ in 0..<4 { group.addTask { @concurrent in (0..<20).map { _ in source.advance() } } }
                group.addTask { @concurrent in source.close(); return [] }
                group.addTask { @concurrent in
                    for _ in 0..<50 {
                        // 改过的不会又成当前；关了之后结论不再变。
                        if first.isOutdated { #expect(!first.isCurrent) }
                        if first.isClosed { let before = first.isOutdated; await Task.yield(); #expect(first.isOutdated == before && !first.isCurrent) }
                    }
                    return []
                }
                var all: [ContentVersion] = []
                for await some in group { all += some }
                return all
            }
            let accepted = Set(made).subtracting([source.current])           // 关了之后的那些不算
            #expect(first.isClosed && first.isOutdated == !accepted.isEmpty)
            #expect(accepted.union([first]).filter { !$0.isOutdated }.count == 1)   // 只有关之前最后那一版不算改过
            let expected = accepted.isEmpty ? 0 : 1
            #expect(await eventually { told.withLock { $0 } == expected } && token.isActive)
        }
    }
}
