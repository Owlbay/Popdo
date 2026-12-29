import Foundation
import Updates

/// 把下载好的新版换到应用的位置上，等它报到，没报到就换回来（规格第 5 节）。退出走 `Relaunch`，这里不管收尾。
/// 应用的位置只靠一步对调来改，所以停在哪一步，那里都是完整的一份。
@MainActor final class UpdateReplacer {
    struct Steps: Sendable {
        // 磁盘。默认就是真的，测试换掉其中一步来看出错时怎样。
        var isSameVolume: @Sendable (URL, URL) -> Bool = UpdateDisk.isSameVolume
        var copy: @Sendable (URL, URL) throws -> URL = { try UpdateDisk.copy($0, beside: $1) }
        var flush: @Sendable (URL) throws -> Void = UpdateDisk.flush
        var verify: @Sendable (StagedUpdate, URL) async throws -> Void = { try await $0.verify(at: $1) }
        var swap: @Sendable (URL, URL) throws -> Void = UpdateDisk.swap
        var codeHash: @Sendable (URL) -> Data? = UpdateDisk.codeHash

        // 进程。
        /// 打开那个位置上的应用，返回它的进程号，没开成是空。
        var open: @MainActor (URL, [String]) async -> pid_t?
        var isRunning: @Sendable (pid_t, String) -> Bool = UpdateProcess.isOurs
        /// 结束这次打开的新版，返回真即确定不在了。
        var stop: @Sendable (String) async -> Bool = { await UpdateProcess.stop($0) }
        /// 单实例锁，已经拿着也算拿到。拿不到说明另有一份在运行。
        var takeLock: @MainActor () -> Bool
        var yieldLock: @MainActor () -> Void

        /// 备好提示，要用时再显示。对调以后应用的位置上是另一个版本，不能那时才去包里取文字和图。
        var prepare: @MainActor (Trouble) -> @MainActor () async -> Void
        /// 在访达中显示。
        var reveal: @MainActor (URL) -> Void
    }
    enum Trouble {
        /// 应用的位置上是能用的一份，只是没打开。
        case notOpened
        /// 应用的位置上是起不来的新版，旧版在访达中选中着。
        case stranded
    }
    /// - Parameter current: 正在运行的这一版的代码哈希。读不出来（如自己构建、没有签好名的）就是空，这时换回去之前不核对，照样换回：旧包原本就读不出，总比留着起不来的新版好。
    private struct Job { var staged: StagedUpdate, package: URL, ticket: UpdateHandover.Ticket, current: Data? }
    /// 进程没了，系统还要几毫秒才放开它的锁。等这么久仍拿不到，才算另有一份在运行。
    private static let lockPatience = Duration.milliseconds(1500)
    private let place: UpdatePlace, edition: String, handover: UpdateHandover, patience: Duration, steps: Steps

    /// - Parameters:
    ///   - edition: 正在运行的这一版，写法同 `UpdateHandover.edition`。
    ///   - patience: 新版要在多久之内报到。
    init(place: UpdatePlace, edition: String, handover: UpdateHandover, patience: Duration = .seconds(20), steps: Steps) {
        self.place = place; self.edition = edition; self.handover = handover; self.patience = patience; self.steps = steps
    }

    /// 准备好就走一次退出。准备没成、或退出被拦下时，这一份照常运行；过了退出那一关，不论结果如何这一份都要退出。
    func install(_ staged: StagedUpdate, through relaunch: Relaunch) async -> UpdateOutcome {
        let job: Job
        do { job = try await prepare(staged) } catch { return .failed(Self.failure(error, staged)) }
        let outcome = await relaunch.request(replacing: { await self.replace(job) })
        if outcome == .postponed { await clean(job) }
        return outcome
    }

    // MARK: 退出之前

    /// 费时间的、会出错的尽量在这里做完，那时功能都还开着。
    @concurrent private func prepare(_ staged: StagedUpdate) async throws -> Job {
        guard place.canReplace else { throw CocoaError(.fileWriteNoPermission) }
        UpdateDisk.remove(UpdateDisk.leftovers(beside: place.app, downloads: nil))   // 上次没删掉的
        // 先开票再拷：中途断电，下次启动看见它就知道旁边可能有剩下的。
        let ticket = try handover.issue(for: UpdateHandover.edition(staged.version.description, String(staged.manifest.build)))
        var package = staged.app
        do {
            if !steps.isSameVolume(package, place.app) {
                package = try steps.copy(package, place.app)
                try await steps.verify(staged, package)
            }
            try steps.flush(package)
            return Job(staged: staged, package: package, ticket: ticket, current: steps.codeHash(place.app))
        } catch {
            _ = handover.revoke(ticket)
            UpdateDisk.discardCopy(package)
            throw error
        }
    }
    private nonisolated static func failure(_ error: any Error, _ staged: StagedUpdate) -> UpdateFailure {
        if error is UpdateError { return .rejected(staged.version) }
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace || (error as? POSIXError)?.code == .ENOSPC { return .diskFull(needs: staged.manifest.size * 4) }   // 与下载时要留的一样多
        return .replaceDenied
    }
    @concurrent private func clean(_ job: Job) async {
        _ = handover.revoke(job.ticket)
        UpdateDisk.discardCopy(job.package)
    }

    // MARK: 收尾之后

    /// 键已经撤下。锁从这里一直拿到打开之前：中间要是有别的一份起来，它会把票和旁边的包当成剩下的清掉。
    /// 返回后这一份就退出。
    private func replace(_ job: Job) async -> UpdateOutcome {
        let tellNotOpened = steps.prepare(.notOpened), tellStranded = steps.prepare(.stranded)
        // 已经另有一份在运行，不从它底下把包换走。这一份照样退出，留那一份。
        guard await holdsLock() else {
            await clean(job)
            return .failed(.replaceDenied)
        }
        // 退出前的询问可能停了很久，所以再核对一次。
        do { try await verify(job) } catch { return await reopen(job, .rejected, tellNotOpened) }
        do { try await swap(job) } catch { return await reopen(job, .denied, tellNotOpened) }
        steps.yieldLock()
        if await hasArrived(job) { return .replaced }

        // 它可能只是慢或卡住。先确定它不在了，再换回来，否则会有两份同时运行。
        guard await steps.stop(job.ticket.argument) else { return await strand(job, tellStranded, tellNotOpened) }
        // 它不在了，锁却一直有人占着：用户自己又开了一份。那一份不是我们开的，不动它，也不从它底下把包换走。
        guard await holdsLock() else {
            await clean(job)
            return .replaced
        }
        handover.leave(notice(job, .rolledBack))   // 先写再换：换完断电，下次打开也说得出原因
        // 等的这段时间旧包没人看着，与换下来时不同就不换回去。
        guard await codeHash(job.package) == job.current, (try? await swap(job)) != nil else { return await strand(job, tellStranded, tellNotOpened) }
        return await reopen(job, .rolledBack, tellNotOpened)
    }
    private func holdsLock() async -> Bool {
        let end = SuspendingClock.now + Self.lockPatience
        while !steps.takeLock() {
            guard .now < end else { return false }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return true
    }
    @concurrent private func codeHash(_ package: URL) async -> Data? { steps.codeHash(package) }
    @concurrent private func verify(_ job: Job) async throws { try await steps.verify(job.staged, job.package) }
    /// 系统可能会停下来问用户，不能占着主线程。
    @concurrent private func swap(_ job: Job) async throws { try steps.swap(place.app, job.package) }

    /// 打开新版并等它报到。它没开成、中途退出了就不再等。
    private func hasArrived(_ job: Job) async -> Bool {
        enum Opening { case pending, failed, opened(pid_t) }
        let app = place.app, argument = job.ticket.argument, end = SuspendingClock.now + patience   // 电脑睡着的时间不算
        var opening = Opening.pending
        // 系统可能停在它自己的询问上，所以打开与计时同时进行。
        Task { opening = await steps.open(app, [argument]).map(Opening.opened) ?? .failed }
        wait: while .now < end, !handover.hasArrived(job.ticket) {
            switch opening {
            case .failed: break wait
            case .opened(let pid) where !steps.isRunning(pid, argument): break wait
            default: try? await Task.sleep(for: .milliseconds(50))
            }
        }
        return handover.hasArrived(job.ticket) || handover.revoke(job.ticket)
    }
    private func notice(_ job: Job, _ reason: UpdateNotice.Reason) -> UpdateNotice {
        UpdateNotice(reason: reason, version: job.staged.version.description, kept: edition, package: reason == .denied ? job.staged.app : nil)
    }
    /// 应用的位置上是旧版，重新打开它。打不开时提示一次，原因留着，用户自己打开后仍看得到。
    private func reopen(_ job: Job, _ reason: UpdateNotice.Reason, _ tellFailure: @MainActor () async -> Void) async -> UpdateOutcome {
        await clean(job)
        handover.leave(notice(job, reason))
        steps.yieldLock()
        if await steps.open(place.app, []) == nil { await tellFailure() }
        return switch reason {
        case .rolledBack: .failed(.rolledBack(job.staged.version))
        case .denied: .failed(.replaceDenied)
        case .rejected: .failed(.rejected(job.staged.version))
        }
    }
    /// 换不回来。应用的位置上是完整的新版，只是没起来；旧版还在换下来的地方，先选中它再说。
    private func strand(_ job: Job, _ tell: @MainActor () async -> Void, _ tellMissing: @MainActor () async -> Void) async -> UpdateOutcome {
        steps.yieldLock()
        if FileManager.default.fileExists(atPath: job.package.path) {
            steps.reveal(job.package)
            await tell()
        } else { await tellMissing() }   // 旧版也没了，只剩应用位置上的那一份
        return .failed(.replaceDenied)
    }
}
