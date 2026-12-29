import Contracts
import CoreVideo
import Foundation
import Synchronization
import Testing
import ToolkitTestSupport
@testable import WorkBudget

private let mib = 1 << 20, folder = URL(filePath: "/index")

/// 一条照着真实写法跑的后台工作：每批之前 `turn()`，数一数派发了几批。
private final class Scan: Sendable {
    let job: any WorkJob, batches = Mutex(0), ending = Mutex<ActionError?>(nil)
    init(_ job: any WorkJob) { self.job = job }
    var count: Int { batches.withLock { $0 } }
    var error: ActionError? { ending.withLock { $0 } }
    func run() -> Task<Void, Never> {
        Task.detached { [self] in
            do throws(ActionError) {
                while true {
                    try await job.turn()
                    batches.withLock { $0 += 1 }
                    try? await Task.sleep(for: .microseconds(200))
                }
            } catch { ending.withLock { $0 = error } }
        }
    }
}
@MainActor private struct Desk {
    let ledger = Ledger(), pressure = FakePressure(), center: WorkCenter, owner: Owner, work: any Workload
    init() {
        center = WorkCenter(pressure: pressure)
        owner = Owner(component: "search.index", ledger: ledger)
        work = center.service(for: owner)
    }
    /// 等到确实停住：停住之后再过一会儿也没有新的一批。
    func isHeld(_ scan: Scan, _ state: WorkState) async -> Bool {
        guard scan.job.state == state else { return false }
        try? await Task.sleep(for: .milliseconds(10))                     // 正在做的那批做完
        let count = scan.count
        try? await Task.sleep(for: .milliseconds(20))
        return scan.count == count && scan.job.state == state
    }
    func isMoving(_ scan: Scan) async -> Bool {
        let count = scan.count
        return await eventually { scan.count > count + 2 }
    }
}

@MainActor @Suite struct 后台退让 {
    private let desk = Desk()

    @Test func 录屏长截图前台操作与系统紧张时停派下一批_说得出原因_解除后自己接着做() async throws {
        let scan = Scan(try desk.work.begin("重建索引", .background, writingTo: folder)), task = scan.run()
        #expect(await desk.isMoving(scan))

        for (kind, reason) in [(WorkKind.recording, DeferralReason.recording), (.longCapture, .longCapture), (.foreground, .foreground)] {
            let other = try desk.work.begin("别的", kind)
            #expect(await desk.isHeld(scan, .deferred(reason)))
            #expect(other.state == .running)
            other.finish()
            #expect(await desk.isMoving(scan) && scan.job.state == .running)
        }
        for (pressure, reason) in [(Pressure.memory, DeferralReason.memory), (.thermal, .thermal)] {
            desk.pressure.set([pressure])
            #expect(await desk.isHeld(scan, .deferred(reason)))
            desk.pressure.set([])
            #expect(await desk.isMoving(scan))
        }
        desk.pressure.setFree(WorkCenter.backgroundReserve - 1)
        #expect(await eventually { scan.job.state == .deferred(.disk) })
        #expect(await desk.isHeld(scan, .deferred(.disk)))
        desk.pressure.nudge()                                             // 有动静但还是不够
        #expect(await desk.isHeld(scan, .deferred(.disk)))
        desk.pressure.setFree(WorkCenter.backgroundReserve); desk.pressure.nudge()
        #expect(await desk.isMoving(scan))
        scan.job.finish(); await task.value
        #expect(desk.ledger.entries().isEmpty && desk.pressure.observerCount == 0)
    }

    @Test func 几个原因叠在一起_解除一个还等着别的() async throws {
        let scan = Scan(try desk.work.begin("初扫", .background)), task = scan.run()
        let video = try desk.work.begin("录屏", .recording), search = try desk.work.begin("搜索", .foreground)
        desk.pressure.set([.memory, .thermal])
        #expect(scan.job.state == .deferred(.recording))
        video.pause()                                                     // 录屏暂停仍占着会话
        #expect(scan.job.state == .deferred(.recording))
        video.finish(); #expect(await desk.isHeld(scan, .deferred(.memory)))
        desk.pressure.set([.thermal]); #expect(scan.job.state == .deferred(.thermal))
        desk.pressure.set([]); #expect(scan.job.state == .deferred(.foreground))
        search.pause(); #expect(await desk.isMoving(scan))
        search.finish(); scan.job.finish(); await task.value
    }

    @Test func 压力解除不恢复用户暂停的() async throws {
        let scan = Scan(try desk.work.begin("初扫", .background)), task = scan.run()
        #expect(await desk.isMoving(scan))
        scan.job.pause()
        #expect(await desk.isHeld(scan, .paused))
        #expect(desk.pressure.observerCount == 0)                         // 没人要让路就不听
        let video = try desk.work.begin("录屏", .recording)
        desk.pressure.set([.memory])
        #expect(scan.job.state == .paused)                                // 不能显示成会自己恢复
        video.finish(); desk.pressure.set([])
        #expect(await desk.isHeld(scan, .paused))

        desk.pressure.set([.memory])                                      // 没在听的时候变紧张，恢复时要重新读
        scan.job.resume()
        #expect(await desk.isHeld(scan, .deferred(.memory)))
        desk.pressure.set([])
        #expect(await desk.isMoving(scan))
        scan.job.finish(); await task.value
    }

    @Test func 停用或已结束的不因压力解除而恢复() async throws {
        desk.pressure.set([.memory])
        let revoked = Scan(try desk.work.begin("初扫", .background)), first = revoked.run()
        let other = Owner(component: "search.files", ledger: desk.ledger)
        let ended = Scan(try desk.center.service(for: other).begin("缩略图", .background)), second = ended.run()
        #expect(await desk.isHeld(revoked, .deferred(.memory)) && ended.job.state == .deferred(.memory))
        ended.job.finish()                                                // 撤权时组件这样结束它
        await second.value
        #expect(ended.error == .cancelled && ended.job.state == .stopped)
        desk.owner.revoke()
        revoked.job.finish()                                              // 停用时靠这一句放行，压力还在
        await first.value
        desk.pressure.set([])
        #expect(revoked.error == .disabled("search.index") && revoked.count == 0 && ended.count == 0)
        #expect(throws: ActionError.disabled("search.index")) { try desk.work.begin("再来", .background) }
    }

    @Test func 停止与取消立即返回_不等队列排空() async throws {
        let export = try desk.work.begin("转码", .foreground), stuck = try await export.take(.gifExport, bytes: 1)
        let waiting = try desk.work.begin("转码二", .foreground)
        let blocked = Task { () -> ActionError? in do throws(ActionError) { _ = try await waiting.take(.gifExport, bytes: 1); return nil } catch { return error } }
        let cancelled = Task { () -> ActionError? in do throws(ActionError) { _ = try await waiting.take(.gifExport, bytes: 1); return nil } catch { return error } }
        try await Task.sleep(for: .milliseconds(10))
        cancelled.cancel()
        #expect(await cancelled.value == .cancelled)
        waiting.finish(); waiting.finish()
        #expect(await blocked.value == .cancelled)                        // 前面那一项还没做完
        await #expect(throws: ActionError.cancelled) { try await waiting.turn() }
        #expect(throws: ActionError.cancelled) { try waiting.offer(.videoFrames, bytes: 1) }
        stuck.release(); export.finish()
        #expect(desk.ledger.entries().isEmpty)
    }

    @Test func 已取消的任务一进来就抛_不会挂住() async throws {
        let job = try desk.work.begin("转码", .foreground), held = try await job.take(.gifExport, bytes: 1)
        for _ in 0..<200 {
            let task = Task.detached { () -> ActionError? in
                do throws(ActionError) { _ = try await job.take(.gifExport, bytes: 1); return nil } catch { return error }
            }
            task.cancel()
            #expect(await task.value == .cancelled)
        }
        held.release()
        _ = try await job.take(.gifExport, bytes: 1)                      // 没有留下占着位置的
    }

    @Test func 忘记结束时由析构兜底_不会一直挡着后台() async throws {
        let scan = Scan(try desk.work.begin("初扫", .background)), task = scan.run()
        var video: (any WorkJob)? = try desk.work.begin("录屏", .recording)
        #expect(scan.job.state == .deferred(.recording) && video != nil)
        video = nil
        #expect(await desk.isMoving(scan))
        scan.job.finish(); await task.value
    }

    @Test func 状态变化有通知_清单按登记先后() async throws {
        var seen: [[WorkState]] = []
        let watch = desk.work.changes.observe { [center = desk.center] in seen.append(center.jobs.map(\.state)) }
        let scan = try desk.work.begin("初扫", .background), video = try desk.work.begin("录屏", .recording)
        video.finish(); scan.pause(); scan.finish()
        #expect(seen == [[.running], [.deferred(.recording), .running], [.running], [.paused], []])
        watch.cancel()
        _ = (try desk.work.begin("甲", .background), try desk.work.begin("乙", .foreground))
        #expect(seen.count == 5)
    }
}

@MainActor @Suite struct 处理上限 {
    private let desk = Desk()

    @Test func 视频帧先碰到张数或字节都不再收_交还后继续() throws {
        let job = try desk.work.begin("录屏", .recording)
        var held = [try job.offer(.videoFrames, bytes: 1), try job.offer(.videoFrames, bytes: 1), try job.offer(.videoFrames, bytes: 1)]
        #expect(try !held.contains { $0 == nil } && (job.offer(.videoFrames, bytes: 1)) == nil)      // 第四张
        held[0]?.release(); held[0]?.release()                                                    // 重复交还只算一次
        held[0] = try job.offer(.videoFrames, bytes: 96 * mib - 2)
        #expect(held[0] != nil)
        held[1]?.release()
        #expect(try job.offer(.videoFrames, bytes: 2) == nil)                                     // 张数够，字节超一
        held[1] = try job.offer(.videoFrames, bytes: 1)
        #expect(held[1] != nil)
        #expect(desk.ledger.entries().reduce(0) { $0 + $1.bytes } == 96 * mib)                    // 账本上看得到
        #expect(throws: ActionError.failed(.image, "画面太大，请缩小范围")) { try job.offer(.videoFrames, bytes: 96 * mib + 1) }
        held.forEach { $0?.release() }
        #expect(try job.offer(.videoFrames, bytes: 96 * mib) != nil)                              // 拒收之后照常能用
    }

    @Test func 分块最多四个且合计不超字节_慢处理时等着_放手一块就补一块() async throws {
        let job = try desk.work.begin("OCR", .foreground), running = Mutex((now: 0, peak: 0, bytes: 0, peakBytes: 0))
        let sizes = [30, 30, 40, 10, 64, 20, 20, 5].map { $0 * mib }
        await withTaskGroup(of: Void.self) { group in
            for size in sizes {
                group.addTask {
                    guard let hold = try? await job.take(.textRecognition, bytes: size) else { return }
                    running.withLock { $0.now += 1; $0.bytes += size; $0.peak = max($0.peak, $0.now); $0.peakBytes = max($0.peakBytes, $0.bytes) }
                    try? await Task.sleep(for: .milliseconds(2))
                    running.withLock { $0.now -= 1; $0.bytes -= size }
                    hold.release()
                }
            }
        }
        let peak = running.withLock { $0 }
        #expect(peak.peak > 1 && peak.peak <= 4 && peak.peakBytes <= 64 * mib && peak.now == 0)
        // 字节还有富余时由块数拦下：第五块要等。
        let small = try (0..<4).map { _ in try job.offer(.textRecognition, bytes: 10 * mib) }
        #expect(try small.allSatisfy { $0 != nil } && job.offer(.textRecognition, bytes: 1) == nil)
        small.forEach { $0?.release() }
        await #expect(throws: ActionError.failed(.image, "画面太大，请缩小范围")) { try await job.take(.textRecognition, bytes: 64 * mib + 1) }
        job.finish()
        #expect(desk.ledger.entries().isEmpty)
    }

    @Test func 两类上限互不占用_同一类全应用合计() async throws {
        let other = desk.center.service(for: Owner(component: "record.gif", ledger: desk.ledger))
        let a = try desk.work.begin("转码", .foreground), b = try other.begin("转码", .foreground)
        let held = try a.offer(.gifExport, bytes: 500 * mib)
        #expect(try held != nil && (b.offer(.gifExport, bytes: 1)) == nil && (b.offer(.longImage, bytes: 1)) != nil)
    }

    @Test func 等位置时实时采集在前_用户在等的其次_同类先来后到_大块不被小块插队() async throws {
        let lane = WorkLane("test", maxItems: 2, maxBytes: 10), order = Mutex<[String]>([])
        let user = try desk.work.begin("OCR", .foreground), capture = try desk.work.begin("长截图", .longCapture)
        let first = try await user.take(lane, bytes: 1)
        var tasks: [Task<Void, Never>] = []
        for (name, job, bytes) in [("用户大", user, 10), ("用户小", user, 1), ("采集", capture, 10)] {
            tasks.append(Task { if let hold = try? await job.take(lane, bytes: bytes) { order.withLock { $0.append(name) }; hold.release() } })
            let count = tasks.count
            #expect(await eventually { desk.center.waitingCount == count })                       // 按次序排好
        }
        #expect(try user.offer(lane, bytes: 1) == nil)
        first.release()
        for task in tasks { await task.value }
        #expect(order.withLock { $0 } == ["采集", "用户大", "用户小"])
    }

    @Test func 后台工作等到位置也要先看能不能做() async throws {
        let scan = try desk.work.begin("缩略图", .background), user = try desk.work.begin("OCR", .foreground)
        let got = Mutex(false)
        let task = Task { let hold = try? await scan.take(.textRecognition, bytes: 1); got.withLock { $0 = true }; hold?.release() }
        try await Task.sleep(for: .milliseconds(10))
        #expect(try !got.withLock { $0 } && (scan.offer(.textRecognition, bytes: 1)) == nil)
        let taken = try user.offer(.textRecognition, bytes: 1)            // 停着的后台不占位，也不挡别人
        #expect(taken != nil)
        user.finish(); await task.value
        #expect(got.withLock { $0 })
        taken?.release(); scan.finish()
        #expect(desk.ledger.entries().isEmpty)
    }

    @Test func 暂停和结束时处理中的照常做完并交还_不再派发新的() async throws {
        let job = try desk.work.begin("OCR", .foreground), held = try await job.take(.textRecognition, bytes: 10)
        job.pause()
        #expect(try job.offer(.textRecognition, bytes: 1) == nil)
        held.release()
        #expect(desk.ledger.entries().map(\.label) == ["OCR"])
        job.resume()
        let last = try await job.take(.textRecognition, bytes: 64 * mib)
        job.finish()
        let next = try desk.work.begin("OCR", .foreground)
        #expect(try next.offer(.textRecognition, bytes: 1) == nil)        // 内存还没放掉，就还算着
        last.release()
        #expect(try next.offer(.textRecognition, bytes: 1) != nil)
    }

    @Test func 超限的长图切块后能处理_每块放得下_行不缺() throws {
        let lane = WorkLane.textRecognition, row = 2880 * 4, rows = 41200
        #expect(!lane.fits(row * rows))
        let blocks = try #require(lane.split(rows: rows, bytesPerRow: row, overlap: 200))
        #expect(blocks.first?.lowerBound == 0 && blocks.last?.upperBound == rows)
        #expect(blocks.allSatisfy { $0.count * row <= lane.maxBytes / 4 })                        // 四块能同时处理
        #expect(zip(blocks, blocks.dropFirst()).allSatisfy { $0.upperBound - $1.lowerBound == 200 })
        #expect(lane.split(rows: 100, bytesPerRow: row, overlap: 200) == [0..<100])               // 放得下就不切
        #expect(lane.split(rows: 10, bytesPerRow: 40 * mib)?.count == 10)                         // 一行就过半，一次一块
        #expect(lane.split(rows: 10, bytesPerRow: 65 * mib) == nil)                               // 切不动，请用户缩小范围
        #expect(lane.split(rows: 1000, bytesPerRow: mib, overlap: 40) == nil)
    }

    @Test func 字节按解码后的实际大小算() throws {
        let image = TestImage.make()
        #expect(image.decodedBytes >= image.width * image.height * 4)
        for (format, floor) in [(kCVPixelFormatType_32BGRA, 3840 * 2160 * 4), (kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, 3840 * 2160 * 3 / 2)] {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 3840, 2160, format, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
            let bytes = try #require(buffer).decodedBytes
            #expect(bytes >= floor && bytes < floor * 11 / 10)
            #expect(bytes * 3 <= WorkLane.videoFrames.maxBytes)           // 4K 正好能排三张
        }
    }
}

@MainActor @Suite struct 内存与磁盘紧张 {
    private let desk = Desk(), dropped = Dropped()
    private final class Dropped: Sendable {
        private let names = Mutex<[String]>([])
        func add(_ name: String) { names.withLock { $0.append(name) } }
        var all: [String] { names.withLock { $0 } }
    }
    private let disk = CacheStorage.disk(URL(filePath: "/caches"))
    private func cache(_ name: String, _ storage: CacheStorage = .memory, bytes: Int = 10) throws -> any CacheItem {
        try desk.work.cache("缩略图", in: storage, bytes: bytes) { [dropped] in dropped.add(name) }
    }

    @Test func 内存紧张只丢没人在用的缓存_登记之外的内容一概不碰() async throws {
        let cleaned = Mutex(false)
        let favourite = desk.ledger.hold(label: "收藏", bytes: 99, for: desk.owner) { cleaned.withLock { $0 = true } }
        let hidden = try cache("藏着的"), shown = try cache("显示着的"), file = try cache("磁盘上的", disk)
        let using = try #require(await shown.use())
        desk.pressure.set([.memory])
        #expect(await eventually { dropped.all == ["藏着的"] })
        #expect(await hidden.use() == nil && !cleaned.withLock { $0 } && !favourite.isReleased)
        using.release()                                                   // 还紧张着，用完就丢
        #expect(await eventually { dropped.all == ["藏着的", "显示着的"] })
        #expect(await file.use() != nil)
        file.forget()
        #expect(await eventually { desk.pressure.observerCount == 0 })
        #expect(dropped.all.count == 2 && desk.ledger.entries().map(\.label) == ["收藏"])         // 不再管理不等于清掉
    }

    @Test func 后台缺空间时先清缓存_够了就不停() async throws {
        let old = try cache("旧", disk), new = try cache("新", disk), pressure = desk.pressure
        await old.use()?.release()                                              // 刚用过的排到后面
        let roomy = try desk.work.cache("缩略图", in: disk, bytes: 1) { pressure.setFree(WorkCenter.backgroundReserve) }
        await roomy.use()?.release(); await old.use()?.release()
        pressure.setFree(0)
        let scan = try desk.work.begin("初扫", .background, writingTo: folder)
        try await scan.turn()
        #expect(dropped.all == ["新"])
        #expect(await new.use() == nil); #expect(await roomy.use() == nil); #expect(await old.use() != nil)
        pressure.setFree(nil)                                             // 查不到时不拦
        try await scan.turn()
    }

    @Test func 用户在等的写入缺空间时明确报错_已有内容留着_换位置或腾出后可重试() async throws {
        let pressure = desk.pressure, work = desk.work
        let using = try cache("在用", disk), held = try #require(await using.use())
        let video = try work.begin("录屏", .recording)
        pressure.setFree(10, purgeable: 5)
        try await work.ensureSpace(15, at: folder)                        // 算上系统能腾出来的
        await #expect(throws: ActionError.failed(.diskFull, "磁盘空间不足")) { try await work.ensureSpace(16, at: folder) }
        #expect(dropped.all.isEmpty && video.state == .running)           // 工作没被结束，由调用方收尾
        held.release()
        let freeing = try work.cache("缩略图", in: disk, bytes: 1) { pressure.setFree(100) }
        try await work.ensureSpace(16, at: folder)
        #expect(await freeing.use() == nil && dropped.all == ["在用"])
        pressure.setFree(nil)
        try await work.ensureSpace(.max, at: folder)
    }

    @Test func 清不掉的仍算在账上_下次再试() async throws {
        let broken = Mutex(true)
        let item = try desk.work.cache("缩略图", in: disk, bytes: 7) { if broken.withLock({ $0 }) { throw ActionError.stale } }
        #expect(desk.center.reclaim(.disk) == 0 && desk.center.reclaimableBytes(.disk) == 7)
        broken.withLock { $0 = false }
        #expect(desk.center.reclaimableBytes(.disk, of: "别人") == 0 && desk.center.reclaim(.disk, of: "别人") == 0)
        #expect(desk.center.reclaim(.disk) == 7 && desk.center.reclaimableBytes(.disk) == 0)
        #expect(await item.use() == nil)
        #expect(desk.ledger.entries().isEmpty)
    }

    /// 一份固定位置的内容：丢弃停在半路，等测试放行。
    private final class Shelf: Sendable {
        let content = Mutex<String?>("旧"), isDropping = Mutex(false), go = DispatchSemaphore(value: 0)
        func drop() { isDropping.withLock { $0 = true }; go.wait(); content.withLock { $0 = nil } }
    }

    @Test(arguments: [false, true]) func 正在丢时先等它丢完再答复_原处重建的不会被一起删掉(_ isForgotten: Bool) async throws {
        let shelf = Shelf(), center = desk.center
        let old = try desk.work.cache("缩略图", in: disk, bytes: 1) { shelf.drop() }
        let clearing = Task.detached { center.reclaim(.disk) }
        #expect(await eventually { shelf.isDropping.withLock { $0 } })
        if isForgotten { old.forget(); #expect(desk.ledger.entries().isEmpty) }                   // 停用不必等它
        let answered = Mutex(false)
        let rebuild = Task { () -> (any CacheItem)? in
            let hold = await old.use()
            answered.withLock { $0 = true }
            guard hold == nil else { return nil }
            shelf.content.withLock { $0 = "新" }
            return try desk.work.cache("缩略图", in: disk, bytes: 1) {}
        }
        try await Task.sleep(for: .milliseconds(20))
        #expect(!answered.withLock { $0 } && center.reclaimableBytes(.disk) == 0)
        shelf.go.signal()
        let new = try #require(try await rebuild.value)
        #expect(await clearing.value == 1)
        #expect(await new.use() != nil && shelf.content.withLock { $0 } == "新")
        new.forget()
        #expect(await eventually { desk.pressure.observerCount == 0 })
    }

    @Test func 没丢成的_等着的照常拿到() async throws {
        let shelf = Shelf(), center = desk.center
        let item = try desk.work.cache("缩略图", in: disk, bytes: 1) { shelf.drop(); throw ActionError.stale }
        let clearing = Task.detached { center.reclaim(.disk) }
        #expect(await eventually { shelf.isDropping.withLock { $0 } })
        let asking = Task { await item.use() }
        try await Task.sleep(for: .milliseconds(10))
        shelf.go.signal()
        let hold = try #require(await asking.value)
        #expect(await clearing.value == 0 && center.reclaimableBytes(.disk) == 0)                 // 正在用，不算能清的
        hold.release()
        #expect(center.reclaimableBytes(.disk) == 1)
    }

    @Test(arguments: [false, true]) func 丢弃闭包牵着别的凭据也不会锁死(_ isForgotten: Bool) async throws {
        func nested() throws -> any CacheItem {
            let inner = try cache("里面的")
            return try desk.work.cache("外面的", in: disk, bytes: 1) { withExtendedLifetime(inner) {} }
        }
        let outer = try nested(), center = desk.center
        if isForgotten { outer.forget() } else { #expect(await Task.detached { center.reclaim(.disk) }.value == 1) }
        #expect(await eventually { desk.ledger.entries().isEmpty } && dropped.all.isEmpty)
    }

    @Test func 增减缓存不通知工作状态_一次丢很多也不慢() async throws {
        var sent = 0
        let watch = desk.work.changes.observe { sent += 1 }
        let items = try (0..<5000).map { _ in try desk.work.cache("缩略图", in: .memory, bytes: 1) {} }
        #expect(desk.pressure.observerCount == 1)
        let center = desk.center, start = ContinuousClock.now
        #expect(await Task.detached { center.reclaim(.memory) }.value == 5000)
        #expect(ContinuousClock.now - start < .seconds(1))                // 每丢一份扫一遍要两秒多
        #expect(await eventually { desk.pressure.observerCount == 0 })
        try cache("再来").forget()
        #expect(sent == 0 && desk.ledger.entries().isEmpty && items.count == 5000)
        watch.cancel()
    }

    @Test func 缺空间只清同一个卷上的() async throws {
        let external = URL(filePath: "/Volumes/外置盘/录像"), there = try cache("外置盘上的", .disk(external.appending(path: "预览")))
        let here = try cache("系统盘上的", disk)
        desk.pressure.setFree(0)
        await #expect(throws: ActionError.failed(.diskFull, "磁盘空间不足")) { try await desk.work.ensureSpace(1, at: external) }
        #expect(dropped.all == ["外置盘上的"])
        #expect(await there.use() == nil); #expect(await here.use() != nil)
    }

    @Test func 用户暂停或还在等别的时不为后台清缓存_轮到时再清再看() async throws {
        let kept = try cache("缩略图", disk), pressure = desk.pressure
        pressure.setFree(0)
        let scan = Scan(try desk.work.begin("初扫", .background, writingTo: folder))
        scan.job.pause()
        let video = try desk.work.begin("录屏", .recording), task = scan.run()
        #expect(await desk.isHeld(scan, .paused))
        scan.job.resume()
        #expect(await desk.isHeld(scan, .deferred(.recording)))
        #expect(dropped.all.isEmpty && scan.count == 0)
        video.finish()
        #expect(await eventually { scan.job.state == .deferred(.disk) })  // 清了还是不够
        #expect(await desk.isHeld(scan, .deferred(.disk)))
        #expect(dropped.all == ["缩略图"] && scan.count == 0)
        #expect(await kept.use() == nil)
        scan.job.finish(); await task.value
    }

    @Test func 自己清理缓存腾出空间后_后台接着做() async throws {
        let pressure = desk.pressure, center = desk.center
        let item = try desk.work.cache("预览", in: disk, bytes: 1) { pressure.setFree(WorkCenter.backgroundReserve) }
        let using = try #require(await item.use())
        pressure.setFree(0)
        let scan = Scan(try desk.work.begin("初扫", .background, writingTo: folder)), task = scan.run()
        #expect(await eventually { scan.job.state == .deferred(.disk) })
        using.release()
        #expect(await desk.isHeld(scan, .deferred(.disk)))
        #expect(await Task.detached { center.reclaim(.disk) }.value == 1)
        #expect(await desk.isMoving(scan))
        scan.job.finish(); await task.value
    }

    @Test func 开始监听之前就紧张也认得() async throws {
        desk.pressure.set([.memory])
        #expect(try desk.work.begin("初扫", .background).state == .deferred(.memory))
    }
}

/// 经真实的能力表与运行时走一遍：停用时等着的后台工作要能当场放手。
@MainActor @Suite(.serialized) struct 组件里的重活 {
    private final class Indexer: Component {
        nonisolated static let manifest = ComponentManifest(id: "test.index", title: "索引", enabledByDefault: true,
            actions: [ActionDescriptor(id: "test.index.go", title: "重建", requires: [Capability.workload.id])])
        private let owner: Owner, work: any Workload
        private var job: (any WorkJob)?
        private(set) var written = 0
        init(context: ComponentContext) throws(ActionError) { owner = context.owner; work = try context.service(.workload) }
        func perform(_ call: Invocation) async throws(ActionError) -> Content {
            let job = try work.begin("重建索引", .background)
            self.job = job
            defer { job.finish() }
            for _ in 0..<3 {
                try await job.turn()
                try await owner.run("扫描一批", work: { 1 }) { written += $0 }
            }
            return .empty
        }
        func shutdown() async throws(ActionError) { job?.finish() }
    }

    @Test func 做完释放干净_暂缓中停用立即放手() async throws {
        let bench = Bench(Indexer.self), (center, pressure) = bench.addWorkload()
        try await bench.run("test.index.go")
        #expect(bench.instance(Indexer.self)?.written == 3 && center.jobs.isEmpty && bench.ledger.entries().isEmpty)

        pressure.set([.memory])
        let call = try bench.router.start(Invocation(action: "test.index.go", source: .menu))
        #expect(await eventually { center.jobs.map(\.state) == [.deferred(.memory)] })
        try await bench.runtime.disable(["test.index"])
        _ = await call.value
        pressure.set([])
        #expect(center.jobs.isEmpty && bench.ledger.entries().isEmpty && pressure.observerCount == 0)
        #expect(bench.runtime.state(of: "test.index") == .off)
    }
}

/// A35 的缩影：初扫、本地视频转动图都在跑，再录屏并搜索，同时注入慢编码、低内存、低磁盘，重复五轮。
@MainActor @Suite struct 五轮联合压力 {
    private let desk = Desk()

    @Test(arguments: 1...5) func 后台退让_队列有界_随时可停_收尾归零(_ round: Int) async throws {
        let scan = Scan(try desk.work.begin("初扫", .background, writingTo: folder)), scanning = scan.run()
        let parked = Scan(try desk.work.begin("缩略图", .background)), parking = parked.run()
        parked.job.pause()
        let paused = parked.count                                         // 暂停之前可能已经跑过几批
        let convert = try desk.work.begin("转成动图", .foreground), slot = try await convert.take(.gifExport, bytes: 1)
        let thumbnail = try desk.work.cache("缩略图", in: .memory, bytes: 1) {}

        let video = try desk.work.begin("录屏", .recording), frame = 3840 * 2160 * 4
        let slow = Gate(), peak = Mutex((now: 0, top: 0))
        var kept = 0, lost = 0, encoders: [Task<Void, Never>] = []
        for _ in 0..<30 {                                                 // 编码器全卡住，帧还在来
            guard let hold = try video.offer(.videoFrames, bytes: frame) else { lost += 1; continue }
            kept += 1
            peak.withLock { $0.now += 1; $0.top = max($0.top, $0.now) }
            encoders.append(Task { await slow.wait(); peak.withLock { $0.now -= 1 }; hold.release() })
        }
        #expect(kept == 3 && lost == 27 && peak.withLock { $0.top } == 3)
        let search = try desk.work.begin("搜索", .foreground)
        desk.pressure.set([.memory]); desk.pressure.setFree(0)
        #expect(await desk.isHeld(scan, .deferred(.recording)) && convert.state == .running && video.state == .running)
        #expect(await eventually { desk.center.reclaimableBytes(.memory) == 0 })
        await #expect(throws: ActionError.failed(.diskFull, "磁盘空间不足")) { try await desk.work.ensureSpace(1, at: folder) }

        video.finish()                                                    // 编码还卡着，停止不等它
        #expect(video.state == .stopped)
        search.finish(); slot.release(); convert.finish()
        #expect(await desk.isHeld(scan, .deferred(.memory)))
        desk.pressure.setFree(.max); desk.pressure.set([])
        #expect(await desk.isMoving(scan))
        #expect(parked.job.state == .paused && parked.count <= paused + 1)   // 至多把正在做的那批做完
        slow.open()
        for encoder in encoders { await encoder.value }
        scan.job.finish(); parked.job.finish()
        await scanning.value; await parking.value
        #expect(desk.ledger.entries().isEmpty && desk.center.jobs.isEmpty && desk.pressure.observerCount == 0)
    }
}

/// 拼在「仍占用：…」后面，英文是句子中间的词。
@MainActor @Suite struct 占用的名字 {
    @Test func 英文里句首不大写() async {
        await #expect(processExitsWith: .success) {
            setenv("POPDO_LANGUAGE", "en", 1)
            try await Task { @MainActor in
                let desk = Desk(), job = try desk.work.begin("a", .longCapture)
                let slot = try await job.take(.gifExport, bytes: 1)
                #expect(desk.ledger.entries().map(\.label).contains("work in progress"))
                slot.release()
            }.value
        }
    }
}
