import Foundation
import Testing
@testable import Updates

/// 模型和它要的东西：时钟由测试拨，记下存过什么、装过什么。
@MainActor private final class ModelBench {
    let release: FakeRelease
    var now = Date(timeIntervalSince1970: 1_800_000_000), saved: [UpdateMemory] = [], installed: [StagedUpdate] = [], outcomes: [UpdateOutcome] = []
    private(set) var model: UpdateModel!
    var transport: FakeTransport { release.transport }
    var lists: Int { transport.asked.count { $0 == FakeRelease.list } }
    init(_ version: String = "0.3.0", memory: UpdateMemory = UpdateMemory(), hasKey: Bool = true, canReplace: Bool = true, starting state: UpdateState = .idle) throws {
        release = try FakeRelease(version)
        model = UpdateModel(updater: try release.updater(hasKey: hasKey), memory: memory, canReplace: canReplace, now: { [weak self] in self?.now ?? .distantPast }, save: { [weak self] in self?.saved.append($0) }, starting: state) { [weak self] staged in
            guard let self else { return .postponed }   // 测试已经走完，模型还在收尾
            installed.append(staged)
            return outcomes.isEmpty ? .replaced : outcomes.removeFirst()
        }
    }
    func until(_ match: @escaping (UpdateState) -> Bool) async -> Bool { await waits { match(self.model.state) } }
    /// 查到新版本为止。
    func found() async throws -> UpdateRelease { model.check(); #expect(await until { $0 != .checking }); return try #require(model.release) }
    func failure() async -> UpdateFailure? { _ = await until { if case .failed = $0 { true } else { false } }; if case .failed(let failure) = model.state { return failure }; return nil }
}

@MainActor @Suite(.timeLimit(.minutes(2))) struct 更新的状态 {
    private let version = AppVersion("0.3.0")!

    @Test func 查到新版本() async throws {
        let bench = try ModelBench(), model = bench.model!
        #expect(model.state == .idle && model.release == nil && model.menuVersion == nil && model.page == UpdateRepository.popdo.releases)
        model.check()
        #expect(model.state == .checking)
        model.check()   // 正在查时再点不算
        #expect(await bench.until { if case .available(let found) = $0 { found.version == self.version } else { false } })
        #expect(bench.lists == 1 && model.menuVersion == version && model.page.lastPathComponent == "v0.3.0")
        #expect(model.memory.lastSuccess == bench.now && model.memory.lastAttempt == bench.now && bench.saved.last == model.memory)
    }
    @Test func 已是最新() async throws {
        let bench = try ModelBench("0.2.0")
        bench.model.check()
        #expect(await bench.until { $0 == .upToDate })
        #expect(bench.model.menuVersion == nil && bench.model.memory.lastSuccess == bench.now)
    }
    @Test(arguments: [(URLError(.notConnectedToInternet), UpdateFailure.offline), (URLError(.cannotFindHost), .unreadable), (URLError(.timedOut), .unreadable), (UpdateError.status(403), .rateLimited), (UpdateError.status(429), .rateLimited),
                      (UpdateError.status(404), .unreadable), (UpdateError.status(500), .unreadable), (UpdateError.blockedAddress, .unreadable), (UpdateError.tooLarge, .unreadable)] as [(any Error, UpdateFailure)])
    func 检查失败归成哪一种(error: any Error, expected: UpdateFailure) async throws {
        let bench = try ModelBench()
        bench.transport[FakeRelease.list] = .error(error)
        bench.model.check()
        #expect(await bench.failure() == expected)
        #expect(bench.model.memory.lastSuccess == nil && bench.model.memory.lastAttempt == bench.now)
    }
    @Test func 列表读不懂_再试一次重新查() async throws {
        let bench = try ModelBench()
        bench.transport[FakeRelease.list] = .data(Data("<html>".utf8))
        bench.model.check()
        #expect(await bench.failure() == .unreadable)
        try bench.release.publishList()
        bench.model.retry()
        #expect(bench.model.state == .checking)
        #expect(await bench.until { if case .available = $0 { true } else { false } })
    }
    @Test func 每种失败配什么按钮() throws {
        let system = try #require(SystemVersion("27.0"))
        for (failure, remedy) in [(.offline, .retry), (.rateLimited, nil), (.unreadable, .openPage), (.rejected(version), .openPage), (.diskFull(needs: 1), .retry), (.systemTooOld(version, needs: system), nil),
                                  (.replaceDenied, .reveal), (.rolledBack(version), .openPage)] as [(UpdateFailure, UpdateFailure.Remedy?)] { #expect(failure.remedy == remedy, "\(failure)") }
    }

    // MARK: 更新

    @Test func 一直做到交给安装那一步() async throws {
        let bench = try ModelBench(), found = try await bench.found()
        bench.model.update()
        #expect(bench.model.state == .downloading(found, percent: 0))
        #expect(await bench.until { $0 == .installing(self.version) })
        #expect(await waits { bench.installed.count == 1 })
        let staged = try #require(bench.installed.first)
        try await staged.verify()
        #expect(bench.model.menuVersion == version)
        bench.model.update(); bench.model.cancel(); bench.model.check(); bench.model.install()   // 正在替换时什么都点不动
        #expect(bench.model.state == .installing(version) && bench.installed.count == 1)
    }
    @Test func 下载时看得到进度() async throws {
        let bench = try ModelBench(), found = try await bench.found()
        bench.transport[bench.release.archive] = .hang
        try bench.release.publish(Data(count: 10), served: Data(count: 10))
        bench.transport[bench.release.archive] = .hang   // 十个字节只来了一个
        bench.model.update()
        #expect(await bench.until { $0 == .downloading(found, percent: 10) })
        bench.model.cancel()
    }
    @Test func 取消回到有新版本_不留文件_还能再来() async throws {
        for name in ["清单", "签名", "压缩包"] {
            let bench = try ModelBench(), found = try await bench.found(), release = bench.release
            let place = name == "清单" ? release.manifest : name == "签名" ? release.signature : release.archive, answer = bench.transport[place]
            bench.transport[place] = .hang
            bench.model.update()
            #expect(await waits { bench.transport.asked.contains(place) })
            bench.model.cancel()
            #expect(bench.model.state == .available(found), "\(name)")
            #expect(await waits { release.scratch.leftovers.isEmpty && bench.transport.ended == bench.transport.asked.count }, "\(name)")
            #expect(bench.model.state == .available(found) && bench.installed.isEmpty, "\(name)")
            bench.transport[place] = answer
            bench.model.update()
            #expect(await waits { bench.installed.count == 1 }, "\(name)")
        }
    }
    @Test func 随便什么时候取消_都回到有新版本且不留文件() async throws {
        let bench = try ModelBench(), found = try await bench.found(), start = ContinuousClock.now
        bench.model.update()
        #expect(await waits { bench.installed.count == 1 })
        let whole = ContinuousClock.now - start
        var cancelled = 0
        for step in 0..<16 {
            let bench = try ModelBench(starting: .available(found))
            bench.model.update()
            try await Task.sleep(for: whole * step / 16)
            guard case .downloading = bench.model.state else { continue }
            bench.model.cancel()
            cancelled += 1
            #expect(await waits { bench.release.scratch.leftovers.isEmpty })
            try await Task.sleep(for: .milliseconds(20))
            #expect(bench.model.state == .available(found) && bench.installed.isEmpty && bench.release.scratch.leftovers.isEmpty, "第 \(step) 次")
        }
        #expect(cancelled > 0)
    }
    @Test func 下载失败归成哪一种() async throws {
        let cases: [(any Error, UpdateFailure)] = [(URLError(.networkConnectionLost), .offline), (URLError(.timedOut), .offline), (URLError(.cannotFindHost), .unreadable), (UpdateError.status(429), .rateLimited), (UpdateError.status(404), .unreadable),
                                                   (UpdateError.blockedAddress, .rejected(version)), (UpdateError.tooManyRedirects, .rejected(version)), (UpdateError.tooLarge, .rejected(version)), (CocoaError(.fileWriteOutOfSpace), .diskFull(needs: FakeApp.good.count * 4))]
        for (error, expected) in cases {
            let bench = try ModelBench(), found = try await bench.found()
            bench.transport[bench.release.archive] = .error(error)
            bench.model.update()
            #expect(await bench.failure() == expected, "\(error)")
            #expect(bench.release.scratch.leftovers.isEmpty && bench.model.release == found && bench.model.menuVersion == version)
            // 能再试的，从下载再来，不重新查。
            guard expected.remedy == .retry else { continue }
            bench.transport[bench.release.archive] = .data(FakeApp.good)
            bench.model.retry()
            #expect(await waits { bench.installed.count == 1 } && bench.lists == 1)
        }
        for (error, expected) in [(UpdateError.badSignature, UpdateFailure.rejected(version)), (.wrongArchive, .rejected(version)), (.brokenCode, .rejected(version)), (.unknownFormat(2), .unreadable), (.unreadableManifest, .unreadable),
                                  (.systemTooOld(needs: SystemVersion("27")!), .systemTooOld(version, needs: SystemVersion("27.0")!))] { #expect(UpdateFailure(updating: error, to: version) == expected) }
    }
    @Test func 收尾被拦下_停在已下载好_再点直接装() async throws {
        let bench = try ModelBench()
        _ = try await bench.found()
        bench.outcomes = [.postponed, .postponed, .replaced]
        bench.model.update()
        #expect(await bench.until { $0 == .downloaded(self.version) })
        let asked = bench.transport.asked.count
        bench.model.check(); bench.model.update()   // 下载好了就不再查，也不重新下载
        #expect(bench.model.state == .downloaded(version))
        bench.model.install()
        #expect(await waits { bench.installed.count == 2 })
        #expect(await bench.until { $0 == .downloaded(self.version) })
        bench.model.install()
        #expect(await waits { bench.installed.count == 3 } && bench.transport.asked.count == asked)
    }
    @Test func 等着的时候包被改了_不装() async throws {
        let bench = try ModelBench()
        _ = try await bench.found()
        bench.outcomes = [.postponed]
        bench.model.update()
        #expect(await bench.until { $0 == .downloaded(self.version) })
        try Data("改了".utf8).write(to: try #require(bench.model.stagedApp).appending(path: "Contents/Resources/字.txt"))
        bench.model.install()
        #expect(await bench.failure() == .rejected(version))
        #expect(bench.installed.count == 1 && bench.model.stagedApp == nil)
        #expect(await waits { bench.release.scratch.leftovers.isEmpty })
    }
    @Test func 系统不让替换_包留着给访达看_再更新时换新的() async throws {
        let bench = try ModelBench()
        _ = try await bench.found()
        bench.outcomes = [.failed(.replaceDenied)]
        bench.model.update()
        #expect(await bench.failure() == .replaceDenied)
        let kept = try #require(bench.model.stagedApp)
        #expect(FileManager.default.fileExists(atPath: kept.path))
        bench.model.clearLeftovers()   // 正留着的不清
        try await Task.sleep(for: .milliseconds(20))
        #expect(FileManager.default.fileExists(atPath: kept.path))
        bench.model.update()
        #expect(await waits { bench.installed.count == 2 && !FileManager.default.fileExists(atPath: kept.path) })
    }
    @Test func 装的时候磁盘不够_再试不用重新下载() async throws {
        let bench = try ModelBench()
        _ = try await bench.found()
        bench.outcomes = [.failed(.diskFull(needs: 9))]
        bench.model.update()
        #expect(await bench.failure() == .diskFull(needs: 9))
        let asked = bench.transport.asked.count
        bench.model.retry()
        #expect(await waits { bench.installed.count == 2 } && bench.transport.asked.count == asked)
    }

    @Test func 退回过的版本菜单不再提_关于页还能再试() async throws {
        let bench = try ModelBench()
        bench.model.didRollBack(from: version)
        #expect(bench.model.state == .failed(.rolledBack(version)) && bench.model.memory.rolledBack == [version] && bench.saved.last?.rolledBack == [version])
        #expect(try await bench.found().version == version && bench.model.menuVersion == nil)
        bench.model.update()
        #expect(await waits { bench.installed.count == 1 })
        // 由安装那一步直接报回来的也一样。
        let other = try ModelBench()
        _ = try await other.found()
        other.outcomes = [.failed(.rolledBack(version))]
        other.model.update()
        #expect(await other.failure() == .rolledBack(version))
        #expect(other.model.memory.rolledBack == [version] && other.model.menuVersion == nil)
    }
    // MARK: 重新打开后报进来的

    @Test func 被系统拒绝_留下的那份看得到_再更新时换新的() async throws {
        let bench = try ModelBench(memory: UpdateMemory(isAutomatic: true)), folder = bench.release.scratch.url.appending(path: "Updates/旧的/package"), app = folder.appending(path: "Popdo.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        bench.model.didFail(.replaceDenied, leaving: app)
        #expect(bench.model.state == .failed(.replaceDenied) && bench.model.stagedApp == app && bench.model.menuVersion == nil && bench.model.memory.rolledBack.isEmpty)
        bench.model.clearLeftovers()   // 正给用户看的不清
        #expect(await automatic(bench) == 1 && bench.model.state == .failed(.replaceDenied) && bench.model.menuVersion == version)   // 那句话不被自动检查冲掉
        #expect(bench.model.stagedApp == app)
        bench.model.proceed()
        #expect(await waits { bench.installed.count == 1 && !FileManager.default.fileExists(atPath: app.path) })
        #expect(bench.model.stagedApp == bench.installed.first?.app)   // 清旧的不碰新下载的
    }
    @Test func 核对不过也不被自动检查冲掉_手动检查照常() async throws {
        let bench = try ModelBench(memory: UpdateMemory(isAutomatic: true)), gone = bench.release.scratch.url.appending(path: "没有")
        bench.model.didFail(.rejected(version), leaving: gone)
        #expect(await automatic(bench) == 1 && bench.model.state == .failed(.rejected(version)) && bench.model.stagedApp == nil)
        _ = try await bench.found()
        guard case .available = bench.model.state else { Issue.record("\(bench.model.state)"); return }
    }
    @Test func 菜单那一行_已下载好就直接装_没查到或正在做就不动() async throws {
        let bench = try ModelBench()
        bench.model.proceed()
        #expect(bench.model.state == .idle)
        let found = try await bench.found()
        bench.outcomes = [.postponed, .replaced]
        bench.model.proceed()
        #expect(bench.model.state == .downloading(found, percent: 0))
        bench.model.proceed()
        #expect(await bench.until { $0 == .downloaded(self.version) })
        let asked = bench.transport.asked.count
        bench.model.proceed()
        #expect(await waits { bench.installed.count == 2 } && bench.transport.asked.count == asked)
        let blocked = try ModelBench(canReplace: false), other = try await blocked.found()
        blocked.model.proceed()
        #expect(blocked.model.state == .available(other) && blocked.transport.asked == [FakeRelease.list])
    }

    @Test func 不能替换或没有公钥时不下载() async throws {
        for (hasKey, canReplace) in [(true, false), (false, true), (false, false)] {
            let bench = try ModelBench(hasKey: hasKey, canReplace: canReplace), found = try await bench.found()
            #expect(!bench.model.canInstall)
            bench.model.update()
            #expect(bench.model.state == .available(found) && bench.transport.asked == [FakeRelease.list])
        }
    }

    // MARK: 记住查到的

    @Test func 查到的记下来_再打开时不联网就有_能直接更新() async throws {
        let bench = try ModelBench(), found = try await bench.found()
        #expect(bench.model.memory.found == found && bench.saved.count == 2)   // 开始时记尝试，查完一起存
        let again = try ModelBench(memory: bench.model.memory)
        #expect(again.model.state == .available(found) && again.model.menuVersion == version && again.model.page == found.page && again.saved.isEmpty && again.transport.asked.isEmpty)
        again.model.proceed()
        #expect(await waits { again.installed.count == 1 } && again.lists == 0 && again.saved.isEmpty)
    }
    @Test func 用不上的不恢复() async throws {
        let found = try await ModelBench().found(), bare = UpdateRelease(version: found.version, page: found.page, files: nil)
        func state(_ release: UpdateRelease, hasKey: Bool = true, rolledBack: Set<AppVersion> = []) throws -> (state: UpdateState, menu: AppVersion?) {
            let bench = try ModelBench(memory: UpdateMemory(rolledBack: rolledBack, found: release), hasKey: hasKey)
            #expect(bench.saved.isEmpty && (bench.model.state == .idle) == (bench.model.release == nil))
            return (bench.model.state, bench.model.menuVersion)
        }
        for old in ["0.1.9", "0.2.0"] { #expect(try state(UpdateRelease(version: #require(AppVersion(old)), page: found.page, files: found.files)).state == .idle, "\(old)") }   // 已经装上了
        #expect(try state(bare).state == .idle && state(bare, hasKey: false).state == .available(bare))
        for page in ["https://evil.com/", "file:///Applications/Popdo.app", "http://github.com/Owlbay/Popdo"] {
            #expect(try state(UpdateRelease(version: version, page: #require(URL(string: page)), files: found.files)).state == .idle, "\(page)")
        }
        #expect(try state(found, rolledBack: [version]) == (.available(found), nil))   // 关于页还能再试，菜单不提
    }
    @Test func 再查时换掉或去掉_查不成不动() async throws {
        let old = try await ModelBench().found(), memory = UpdateMemory(isAutomatic: true, found: old)
        let newer = try ModelBench("0.4.0", memory: memory), none = try ModelBench("0.2.0", memory: memory), failing = try ModelBench(memory: memory)
        #expect(await automatic(newer) == 1 && newer.model.memory.found?.version == AppVersion("0.4.0") && newer.model.menuVersion == AppVersion("0.4.0") && newer.model.state == newer.model.release.map { .available($0) })
        #expect(await automatic(none) == 1 && none.model.memory.found == nil && none.model.menuVersion == nil && none.model.state == .upToDate)
        failing.transport[FakeRelease.list] = .error(URLError(.notConnectedToInternet))
        #expect(await automatic(failing) == 1 && failing.model.state == .available(old))
        failing.model.check()
        #expect(await failing.failure() == .offline && failing.model.memory.found == old && failing.model.menuVersion == version && failing.saved.allSatisfy { $0.found == old })
    }
    @Test func 上次没装成的先说_新版本仍在() async throws {
        let found = try await ModelBench().found()
        for failure in [UpdateFailure.replaceDenied, .rejected(version)] {
            let bench = try ModelBench(memory: UpdateMemory(found: found))
            bench.model.didFail(failure)
            #expect(bench.model.state == .failed(failure) && bench.model.release == found && bench.model.menuVersion == version && bench.saved.isEmpty)
        }
        let bench = try ModelBench(memory: UpdateMemory(found: found))
        bench.model.didRollBack(from: version)
        #expect(bench.model.state == .failed(.rolledBack(version)) && bench.model.release == found && bench.model.menuVersion == nil && bench.saved.count == 1)
    }
    @Test func 记着的地址失效或被改过_说清楚_不再记着失效的() async throws {
        let found = try await ModelBench().found(), files = try #require(found.files)
        func bench(_ manifest: URL) throws -> ModelBench {
            try ModelBench(memory: UpdateMemory(found: UpdateRelease(version: version, page: found.page, files: .init(archive: files.archive, manifest: manifest, signature: files.signature, size: files.size))))
        }
        let gone = try bench(#require(URL(string: "https://github.com/没有了"))), changed = try bench(#require(URL(string: "https://evil.com/update.json")))
        gone.model.update()
        #expect(await gone.failure() == .unreadable && gone.model.memory.found == nil && gone.saved.count == 1)
        _ = try await gone.found()   // 再查一次就好
        #expect(gone.model.state == .available(found) && gone.model.memory.found == found)
        changed.transport[try #require(URL(string: "https://evil.com/update.json"))] = .error(UpdateError.blockedAddress)   // 名单外的，真的出口不去
        changed.model.update()
        #expect(await changed.failure() == .rejected(version) && changed.installed.isEmpty && changed.release.scratch.leftovers.isEmpty)
    }

    // MARK: 自动检查

    private func automatic(_ bench: ModelBench, isRecovering: Bool = false) async -> Int {
        let before = bench.lists
        bench.model.checkIfDue(isRecovering: isRecovering)
        #expect(await waits { bench.model.job == nil })   // 做完或没开始
        return bench.lists - before
    }
    @Test func 开关关着或在恢复模式_零请求() async throws {
        let off = try ModelBench(), on = try ModelBench(memory: UpdateMemory(isAutomatic: true))
        #expect(await automatic(off) == 0 && off.saved.isEmpty && off.model.memory.lastAttempt == nil)
        #expect(await automatic(on, isRecovering: true) == 0 && on.saved.isEmpty)
        #expect(await automatic(on) == 1)
        off.model.isAutomatic = true
        #expect(off.saved.last?.isAutomatic == true)
        #expect(await automatic(off) == 1)
        // 恢复模式下手动照样能查能装。
        _ = try await on.found()
        on.model.update()
        #expect(await waits { on.installed.count == 1 })
    }
    @Test func 成功后24小时内不再自动查_手动不受限() async throws {
        let bench = try ModelBench("0.2.0", memory: UpdateMemory(isAutomatic: true))
        #expect(await automatic(bench) == 1 && bench.model.state == .upToDate)
        bench.now += 24 * 3600 - 1
        #expect(await automatic(bench) == 0)
        for _ in 0..<2 { bench.model.check(); #expect(await bench.until { $0 == .upToDate }) }
        #expect(bench.lists == 3)
        bench.now += 24 * 3600   // 手动成功的也算，从那时起再满一天
        #expect(await automatic(bench) == 1)
    }
    @Test func 失败后1小时内不重试_而且不出声() async throws {
        let bench = try ModelBench(memory: UpdateMemory(isAutomatic: true))
        bench.transport[FakeRelease.list] = .error(URLError(.notConnectedToInternet))
        #expect(await automatic(bench) == 1 && bench.model.state == .idle && bench.model.memory.lastSuccess == nil)
        bench.now += 3599
        #expect(await automatic(bench) == 0)
        bench.now += 1
        #expect(await automatic(bench) == 1 && bench.model.state == .idle)
        try bench.release.publishList()
        bench.now += 3600
        #expect(await automatic(bench) == 1 && bench.model.menuVersion == version)
    }
    @Test func 时钟往回调过也不会一直不查() async throws {
        let bench = try ModelBench(memory: UpdateMemory(isAutomatic: true, lastSuccess: .distantFuture, lastAttempt: .distantFuture))
        #expect(await automatic(bench) == 1 && bench.model.memory.lastSuccess == bench.now)
    }
    @Test func 自动检查不冲掉退回的那句_也不打断下载() async throws {
        let bench = try ModelBench(memory: UpdateMemory(isAutomatic: true))
        bench.model.didRollBack(from: version)
        #expect(await automatic(bench) == 1 && bench.model.state == .failed(.rolledBack(version)) && bench.model.release?.version == version)
        let busy = try ModelBench(memory: UpdateMemory(isAutomatic: true)), found = try await busy.found()
        busy.transport[busy.release.archive] = .hang
        busy.model.update()
        #expect(await waits { busy.transport.asked.contains(busy.release.archive) })
        busy.now += 48 * 3600
        busy.model.clearLeftovers()   // 正在下载的不清
        busy.model.checkIfDue(isRecovering: false)
        try await Task.sleep(for: .milliseconds(20))
        #expect(busy.lists == 1 && !busy.release.scratch.leftovers.isEmpty)
        guard case .downloading(found, _) = busy.model.state else { Issue.record("下载被打断"); return }
        busy.model.cancel()
    }
    @Test func 自动查到一半点了检查_只认后一次() async throws {
        let bench = try ModelBench(memory: UpdateMemory(isAutomatic: true))
        bench.transport[FakeRelease.list] = .hang
        bench.model.checkIfDue(isRecovering: false)
        #expect(await waits { bench.lists == 1 } && bench.model.state == .idle)
        try bench.release.publishList()
        bench.model.check()
        #expect(bench.model.state == .checking)
        #expect(await bench.until { if case .available = $0 { true } else { false } })
        #expect(await waits { bench.transport.ended == 2 })
    }
    @Test func 只有自动检查等网络_手动与下载都不等() async throws {
        let bench = try ModelBench(memory: UpdateMemory(isAutomatic: true))
        #expect(await automatic(bench) == 1 && bench.transport.waited == [true])
        _ = try await bench.found()
        #expect(bench.transport.waited == [true, false])
        bench.model.update()
        #expect(await waits { bench.installed.count == 1 } && bench.transport.waited == [true, false, false, false, false])
    }
    @Test func 等网络时不出声_不重复查_记的是开始的时间() async throws {
        let bench = try ModelBench(memory: UpdateMemory(isAutomatic: true)), start = bench.now
        bench.transport[FakeRelease.list] = .hang
        bench.model.checkIfDue(isRecovering: false)
        #expect(await waits { bench.lists == 1 } && bench.model.state == .idle && bench.model.memory.lastAttempt == start)
        bench.now += 7200
        bench.model.checkIfDue(isRecovering: false)
        try await Task.sleep(for: .milliseconds(20))
        #expect(bench.lists == 1 && bench.model.memory.lastAttempt == start)
        bench.model.isAutomatic = false
    }
    @Test func 等网络时点了检查_马上换成不等的() async throws {
        let bench = try ModelBench(memory: UpdateMemory(isAutomatic: true))
        bench.transport[FakeRelease.list] = .hang
        bench.model.checkIfDue(isRecovering: false)
        #expect(await waits { bench.lists == 1 })
        bench.transport[FakeRelease.list] = .error(URLError(.notConnectedToInternet))
        bench.model.check()
        #expect(bench.model.state == .checking)
        #expect(await bench.failure() == .offline && bench.transport.waited == [true, false])
        #expect(await waits { bench.transport.ended == 2 })
    }
    @Test func 关掉自动检查_停掉正在等的_手动与下载不受影响() async throws {
        let bench = try ModelBench(memory: UpdateMemory(isAutomatic: true))
        let answer = bench.transport[FakeRelease.list]
        bench.transport[FakeRelease.list] = .hang
        bench.model.checkIfDue(isRecovering: false)
        #expect(await waits { bench.lists == 1 })
        bench.model.isAutomatic = false
        #expect(await waits { bench.transport.ended == 1 } && bench.model.state == .idle && bench.model.memory.lastSuccess == nil)
        // 手动的那次、下载中途关开关，都接着做。
        bench.model.isAutomatic = true
        bench.model.check()
        #expect(await waits { bench.lists == 2 })
        bench.model.isAutomatic = false
        try await Task.sleep(for: .milliseconds(20))
        #expect(bench.transport.ended == 1 && bench.model.state == .checking)
        let busy = try ModelBench(memory: UpdateMemory(isAutomatic: true)), found = try await busy.found()
        busy.transport[busy.release.manifest] = .hang
        busy.model.update()
        #expect(await waits { busy.transport.asked.count == 2 })
        busy.model.isAutomatic = false
        try await Task.sleep(for: .milliseconds(20))
        #expect(busy.transport.ended == 1 && busy.model.state == .downloading(found, percent: 0))
        busy.model.cancel()
        bench.transport[FakeRelease.list] = answer
    }
}
