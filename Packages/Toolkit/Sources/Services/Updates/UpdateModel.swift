import Foundation
import Observation

/// 关于页右侧与版本下面那行的样子（规格第 1 节）。
public enum UpdateState: Equatable, Sendable {
    /// 没查过。
    case idle
    case checking
    /// 时间在 `UpdateMemory.lastSuccess`。
    case upToDate
    case available(UpdateRelease)
    case downloading(UpdateRelease, percent: Int)
    /// 已下载好，重新打开被拦下了。
    case downloaded(AppVersion)
    case installing(AppVersion)
    case failed(UpdateFailure)
}

/// 要记住的几样。存在哪、叫什么由调用方定。
public struct UpdateMemory: Equatable, Sendable {
    /// 自动检查更新。没问过用户之前是关的。
    public var isAutomatic: Bool
    public var lastSuccess: Date?, lastAttempt: Date?
    /// 装过却打不开、退回来的版本。
    public var rolledBack: Set<AppVersion>
    /// 上次查到的新版本，重新打开后接着用。里面的地址不必可信：下载时照样过主机名单、验签与核对。
    public var found: UpdateRelease?
    public init(isAutomatic: Bool = false, lastSuccess: Date? = nil, lastAttempt: Date? = nil, rolledBack: Set<AppVersion> = [], found: UpdateRelease? = nil) {
        self.isAutomatic = isAutomatic; self.lastSuccess = lastSuccess; self.lastAttempt = lastAttempt; self.rolledBack = rolledBack; self.found = found
    }
    /// 距上次成功满 24 小时，且距上次尝试满 1 小时。
    func isDue(at now: Date) -> Bool {
        // 记着将来的时间，说明电脑的时钟往回调过，不能一直等到那一天。
        func hasPassed(_ interval: TimeInterval, since date: Date?) -> Bool { date.map { now < $0 || now.timeIntervalSince($0) >= interval } ?? true }
        return hasPassed(24 * 3600, since: lastSuccess) && hasPassed(3600, since: lastAttempt)
    }
}

/// 替换应用的那一步，由 App 实现。交给它时包刚核对过；要先拷到别处的，拷完再调一次 `StagedUpdate.verify(at:)`。
public enum UpdateOutcome: Equatable, Sendable {
    /// 新版已经起来，这一份马上退出。
    case replaced
    /// 用户取消，或有功能正在关闭。包留着，可以再来。
    case postponed
    case failed(UpdateFailure)
}
public typealias UpdateInstaller = @MainActor (StagedUpdate) async -> UpdateOutcome

/// 更新走到哪一步。关于页、菜单与替换都只看它。
@MainActor @Observable public final class UpdateModel {
    public private(set) var state: UpdateState
    /// 查到的新版本，下载、失败时也还在。
    public private(set) var release: UpdateRelease?
    public private(set) var memory: UpdateMemory { didSet { if memory != oldValue { save(memory) } } }
    /// 能不能下载并替换。不能时「更新」改成「打开下载页」。
    public let canInstall: Bool
    private let updater: Updater, now: () -> Date, save: (UpdateMemory) -> Void, installer: UpdateInstaller
    @ObservationIgnored private(set) var job: (task: Task<Void, Never>, isAutomatic: Bool)?
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var failedWhileChecking = false
    private var staged: StagedUpdate?
    /// 上一次运行时下载好、没能换上的那一份，只用来在访达中显示。
    private var left: URL?

    /// - Parameters:
    ///   - canReplace: 应用所在的位置能不能替换。没有公钥的，这里传什么都不能装。
    ///   - save: `memory` 变了就调用。
    ///   - state: 一开始的样子，出图与测试用。不给时，记着的新版本还用得上就从「有新版本」开始。
    public init(updater: Updater, memory: UpdateMemory, canReplace: Bool, now: @escaping () -> Date, save: @escaping (UpdateMemory) -> Void, starting state: UpdateState = .idle,
                install: @escaping UpdateInstaller) {
        let found: UpdateRelease? = if case .available(let release) = state { release } else if state == .idle { memory.found.flatMap { updater.isUsable($0) ? $0 : nil } } else { nil }
        self.updater = updater; self.memory = memory; canInstall = canReplace && updater.key != nil
        self.now = now; self.save = save; self.state = found.map { .available($0) } ?? state; release = found; installer = install
    }

    public var current: AppVersion { updater.current }
    public var build: Int { updater.build }
    public var repository: UpdateRepository { updater.repository }
    /// 「更新内容」与「打开下载页」打开的网页。
    public var page: URL { release?.page ?? repository.releases }
    /// 菜单里那一行的版本，没有就不加。退回过的不再提。
    public var menuVersion: AppVersion? { release.map(\.version).flatMap { memory.rolledBack.contains($0) ? nil : $0 } }
    /// 「在访达中显示新版本」显示的那一份。每次现看磁盘，已经不在了就是空。
    public var stagedApp: URL? { (staged?.app ?? left).flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } }
    public var isAutomatic: Bool {
        get { memory.isAutomatic }
        set {
            memory.isAutomatic = newValue
            if !newValue, job?.isAutomatic == true { end() }   // 可能正等着网络，关了就不能再发
        }
    }

    // MARK: 检查

    /// 用户点的，不受间隔限制，也不等网络。自动的那次还在等时，由这一次接过来。下载好了等着装、正在装时不查。
    public func check() {
        guard canCheck else { return }
        state = .checking
        startChecking(isAutomatic: false)
    }
    /// 启动完成、唤醒、日期变更时调用。没到时候就什么都不做；没有网络先等着，查的过程与失败都不显示。
    public func checkIfDue(isRecovering: Bool) {
        guard memory.isAutomatic, !isRecovering, job == nil, canCheck, memory.isDue(at: now()) else { return }
        startChecking(isAutomatic: true)
    }
    private var canCheck: Bool {
        switch state {
        case .idle, .upToDate, .available, .failed: true
        case .checking, .downloading, .downloaded, .installing: false
        }
    }
    private func startChecking(isAutomatic: Bool) {
        memory.lastAttempt = now()
        begin(isAutomatic: isAutomatic) { [updater] model, round in
            do {
                let found = try await updater.newest(waitsForNetwork: isAutomatic)
                guard model.round == round else { return }
                var memory = model.memory
                memory.lastSuccess = model.now(); memory.found = found
                model.memory = memory   // 一起改，只存一次
                model.release = found
                if isAutomatic, model.isExplaining { return }
                model.state = found.map { .available($0) } ?? .upToDate
            } catch {
                guard model.round == round, !isAutomatic else { return }
                model.failedWhileChecking = true
                model.state = .failed(UpdateFailure(checking: error))
            }
        }
    }

    /// 正写着上次为什么没装成。用户可能还没看到，不能被自动检查冲掉。
    private var isExplaining: Bool {
        switch state {
        case .failed(.rolledBack), .failed(.replaceDenied), .failed(.rejected): true
        default: false
        }
    }

    // MARK: 更新

    /// 菜单里那一行，等于点关于页上的主按钮。正在做、或不能替换时什么都不动。
    public func proceed() {
        if case .downloaded = state { install() } else { update() }
    }
    /// 下载、核对，接着替换并重新打开。
    public func update() {
        guard canInstall, canCheck, let release, release.files != nil else { return }
        if let staged { updater.discard(staged) } else if left != nil { updater.clearLeftovers() }
        staged = nil; left = nil
        state = .downloading(release, percent: 0)
        begin { [updater] model, round in
            do {
                let staged = try await updater.download(release) { percent in Task { @MainActor in model.advance(to: percent, round) } }
                guard model.round == round else { return updater.discard(staged) }   // 刚好在收完时取消
                model.staged = staged
                await model.install(staged)
            } catch {
                guard model.round == round else { return }
                // 附件不在那里了。不再记着，否则没开自动检查的人每次打开都还是它。
                if case .status(404)? = error as? UpdateError { model.memory.found = nil }
                model.fail(UpdateFailure(updating: error, to: release.version))
            }
        }
    }
    private func advance(to percent: Int, _ round: Int) {
        guard round == self.round, case .downloading(let release, let old) = state, percent > old else { return }
        state = .downloading(release, percent: percent)
    }
    /// 停止下载，回到「有新版本」。已经在替换时停不了。
    public func cancel() {
        guard case .downloading(let release, _) = state else { return }
        end()
        state = .available(release)
    }
    /// 「重新打开并更新」：下载好以后再来一次。
    public func install() {
        guard case .downloaded = state, let staged else { return }
        startInstalling(staged)
    }
    private func startInstalling(_ staged: StagedUpdate) {
        state = .installing(staged.version)
        begin { model, _ in await model.install(staged) }
    }
    private func install(_ staged: StagedUpdate) async {
        state = .installing(staged.version)
        do { try await updater.verify(staged) } catch {
            updater.discard(staged)
            self.staged = nil
            return fail(UpdateFailure(updating: error, to: staged.version))
        }
        switch await installer(staged) {
        case .replaced: break
        case .postponed: state = .downloaded(staged.version)
        case .failed(.rolledBack(let version)): didRollBack(from: version)
        case .failed(let failure): fail(failure)
        }
    }
    private func fail(_ failure: UpdateFailure) {
        failedWhileChecking = false
        state = .failed(failure)
    }
    /// 「再试一次」：从没做成的那一步接着来。
    public func retry() {
        guard case .failed = state else { return }
        if failedWhileChecking || release == nil { check() } else if let staged { startInstalling(staged) } else { update() }
    }
    /// 新版没有起来，已经换回这一版。旧版重新打开后也由这里报进来。
    public func didRollBack(from version: AppVersion) {
        memory.rolledBack.insert(version)
        fail(.rolledBack(version))
    }
    /// 重新打开后报进来的：上次替换时没装成。退回来的用 `didRollBack(from:)`，它还要记住版本。
    /// - Parameter app: 下载好的新版本还留在哪里，没有就不给。
    public func didFail(_ failure: UpdateFailure, leaving app: URL? = nil) {
        left = app
        fail(failure)
    }
    /// 清掉上次留下的下载。启动时调用，但刚换上的新版要先报到：没报到之前，换下来的旧包可能就在那里，退回要用。
    public func clearLeftovers() {
        switch state {
        case .downloading, .installing: break
        default: if staged == nil, left == nil { updater.clearLeftovers() }
        }
    }

    // MARK: 一次只做一件

    private func begin(isAutomatic: Bool = false, _ work: @escaping @MainActor (UpdateModel, Int) async -> Void) {
        end()
        let round = round
        job = (Task {
            await work(self, round)
            if self.round == round { job = nil }
        }, isAutomatic)
    }
    /// 之前那件的结果从此不算数。
    private func end() {
        job?.task.cancel()
        job = nil
        round += 1
    }
}
