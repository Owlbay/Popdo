import Contracts
import CryptoKit
import Foundation
@testable import Popdo
import Testing
@testable import Updates

/// 假的应用包里的程序，只为测试编译一次。它照 `UpdateHandover` 写明的约定自己报到，不用应用里的代码：约定改了，这里就等不到。
/// 从不启动真的 Popdo，也不经过启动服务，所以系统不会登记这些假的包。
@MainActor enum FakeProgram {
    enum Mode: String { case arrives, quits, hangs, late }
    private static let source = #"""
    #include <fcntl.h>
    #include <signal.h>
    #include <stdio.h>
    #include <stdlib.h>
    #include <string.h>
    #include <sys/file.h>
    #include <unistd.h>
    int main(int count, char **arguments) {
        const char *mode = getenv("FAKE_MODE"), *folder = getenv("FAKE_FOLDER"), *token = "";
        char waiting[2048], arrived[2048];
        alarm(30);   /* 测试中途断了也不会留在机器上 */
        for (int i = 1; i < count; i++) if (!strncmp(arguments[i], "--update-ticket=", 16)) token = arguments[i] + 16;
        /* 与真的一样先占住单实例锁，占不到就退出；锁一直拿到进程没了为止 */
        int lock = open(getenv("FAKE_LOCK"), O_CREAT | O_RDWR | O_CLOEXEC, 0600);
        if (flock(lock, LOCK_EX | LOCK_NB)) return 3;
        if (!strcmp(mode, "quits")) return 1;
        if (!strcmp(mode, "hangs")) signal(SIGTERM, SIG_IGN);
        if (!strcmp(mode, "arrives")) {
            snprintf(waiting, sizeof waiting, "%s/%s.%s.waiting", folder, token, EDITION);
            snprintf(arrived, sizeof arrived, "%s/%s.%s.arrived", folder, token, EDITION);
            if (rename(waiting, arrived)) return 2;
        }
        for (;;) pause();
    }
    """#
    static func build(_ edition: String, at place: URL) throws {
        let code = place.deletingPathExtension().appendingPathExtension("\(UUID().uuidString).c")
        try Data(source.utf8).write(to: code)
        defer { try? FileManager.default.removeItem(at: code) }
        try #require(run("/usr/bin/xcrun", ["clang", "-arch", "arm64", "-DEDITION=\"\(edition)\"", "-o", place.path, code.path]) == 0)
    }
    @discardableResult static func run(_ path: String, _ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(filePath: path); process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        return process.terminationStatus
    }
}

/// 一张临时的桌子：装好的 0.2.0、下载好的 0.3.0、锁与交接目录都是真的文件，只是在临时目录里。
@MainActor private final class Bench {
    enum Broken: Error { case injected }
    let folder: URL, place: UpdatePlace, staged: StagedUpdate, handover: UpdateHandover
    private let old: UpdateManifest
    var mode = FakeProgram.Mode.arrives, opensNew = true, opensOld = true, opensOldLate = false
    /// 每一步，和走到那时应用位置上是哪一版。
    var log: [String] = [], revealed: [URL] = [], refusal: ActionError?, quits = 0, asks = true
    /// 对调这一步第几次出错，从 1 数。
    var failingSwaps: Set<Int> = []
    private var swaps = 0, lock: InstanceLock?, foreign: InstanceLock?, children: [Process] = []
    private(set) var relaunch: Relaunch!
    var steps: UpdateReplacer.Steps!

    init(_ folder: URL) throws {
        self.folder = folder
        let applications = folder.appending(path: "Applications"), downloads = folder.appending(path: "Caches/Updates"), package = downloads.appending(path: "\(UUID().uuidString)")
        let app = try Self.make("0.2.0", 2, in: applications), fresh = try Self.make("0.3.0", 3, in: package.appending(path: "package"))
        old = Self.manifest("0.2.0", 2)
        let new = Self.manifest("0.3.0", 3)
        staged = StagedUpdate(app: fresh, manifest: new, codeHash: try new.inspectPackage(at: fresh), folder: package)
        place = UpdatePlace(app: app, downloads: downloads); handover = UpdateHandover(folder: folder.appending(path: "Update"))
        lock = InstanceLock(at: lockFile)
        relaunch = Relaunch(.init(quit: { [unowned self] in quits += 1 }, prepare: { [unowned self] in refusal }, withdrawKeys: { [unowned self] in note("撤键"); return Subscription {} },
                                  yieldLock: { [unowned self] in note("让锁"); lock = nil }, open: { [unowned self] in note("重新打开"); return true }, tellFailure: {}))
        steps = .init(open: { [unowned self] in await open($0, $1) }, takeLock: { [unowned self] in takeLock() },
                      yieldLock: { [unowned self] in note("放锁"); lock = nil },
                      prepare: { [unowned self] trouble in { [unowned self] in note(trouble == .stranded ? "提示去打开旧版" : "提示") } }, reveal: { [unowned self] in note("选中旧版"); revealed.append($0) })
    }
    private static func manifest(_ version: String, _ build: Int) -> UpdateManifest {
        UpdateManifest(version: AppVersion(version)!, build: build, minimumSystem: SystemVersion("15.0")!, size: 1000, sha256: SHA256.hash(data: Data()))
    }
    private static var made: [String: URL] = [:]
    /// 编译与签名要零点几秒，每个版本只做一次，以后都拷它。
    private static func make(_ version: String, _ build: Int, in folder: URL) throws -> URL {
        let app = folder.appending(path: "Popdo.app"), files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        if made[version] == nil {
            let model = files.temporaryDirectory.appending(path: "PopdoTests-model-\(ProcessInfo.processInfo.processIdentifier)-\(version)/Popdo.app"), contents = model.appending(path: "Contents")
            for name in ["MacOS", "Resources"] { try files.createDirectory(at: contents.appending(path: name), withIntermediateDirectories: true) }
            let info = ["CFBundleIdentifier": "local.popdo.app", "CFBundleShortVersionString": version, "CFBundleVersion": String(build), "CFBundleExecutable": "Popdo", "CFBundlePackageType": "APPL"]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appending(path: "Info.plist"))
            try Data("资源 \(version)".utf8).write(to: contents.appending(path: "Resources/字.txt"))
            try files.createSymbolicLink(atPath: contents.appending(path: "Resources/链接").path, withDestinationPath: "字.txt")
            try FakeProgram.build("\(version)-\(build)", at: contents.appending(path: "MacOS/Popdo"))
            try #require(try FakeProgram.run("/usr/bin/codesign", ["--force", "--sign", "-", model.path]) == 0)
            made[version] = model
        }
        try files.copyItem(at: made[version]!, to: app)
        return app
    }
    static func forgetModels() { for app in made.values { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }; made = [:] }

    // MARK: 看结果

    var lockFile: URL { folder.appending(path: "instance.lock") }
    var isLocked: Bool { isTaken(lockFile) }
    /// 那里是哪一版；签名、文件有一点不完整都是空。
    func version(at app: URL) -> String? { [old, staged.manifest].first { (try? $0.inspectPackage(at: app)) != nil }?.version.description }
    var installed: String { version(at: place.app) ?? "坏了" }
    /// 应用旁边的临时目录。
    var copies: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: place.app.deletingLastPathComponent().path)) ?? []).filter { $0 != "Popdo.app" } }
    var tickets: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: handover.folder.path)) ?? []).filter { $0 != "notice.json" } }
    var running: [Process] { children.filter(\.isRunning) }
    func note(_ step: String) { log.append("\(step) \(installed)") }
    /// 旧版重新打开后读到的话。
    func notice(as edition: String = "0.2.0-2") -> UpdateNotice? { handover.settle(as: edition, keeping: nil).notice }

    // MARK: 走一遍

    /// 让出锁之后、新版起来之前。
    var beforeNew: () async -> Void = {}
    /// 用户自己又开了一份，等它占住锁。
    func openAnother() async throws -> pid_t {
        let mode = mode
        self.mode = .late; defer { self.mode = mode }
        let pid = try launch(["--show-general"])
        #expect(await eventually { isLocked })
        return pid
    }
    /// 锁换到别人手里。
    func occupy() { lock = nil; foreign = InstanceLock(at: lockFile) }
    /// 头几次拿不到，像进程刚没、系统还没放开它的锁时那样。
    var lateLocks = 0
    private func takeLock() -> Bool {
        if lock != nil { return true }
        if lateLocks > 0 { lateLocks -= 1; return false }
        guard let lock = InstanceLock(at: lockFile) else { return false }
        self.lock = consume lock
        note("拿锁")
        return true
    }

    func open(_ app: URL, _ arguments: [String]) async -> pid_t? {
        let isNew = !arguments.isEmpty
        note(isNew ? "开新的" : "开旧的")
        guard isNew ? opensNew : opensOld else { return nil }
        #expect(!isLocked, "打开之前要先让出锁")
        if isNew { await beforeNew() }
        guard isNew else { return 1 }
        return try? launch(arguments)
    }
    @discardableResult func launch(_ arguments: [String], lock: URL? = nil) throws -> pid_t {
        let process = Process()
        process.executableURL = place.app.appending(path: "Contents/MacOS/Popdo"); process.arguments = arguments
        process.environment = ["FAKE_MODE": mode.rawValue, "FAKE_FOLDER": handover.folder.path, "FAKE_LOCK": (lock ?? lockFile).path]
        try process.run()
        children.append(process)
        return process.processIdentifier
    }
    /// - Parameter patience: 新版报到要的时间。机器忙时起一个进程也要一会儿，等得到的给足。
    func install(patience: Duration? = nil) async -> UpdateOutcome {
        let swap = steps.swap, verify = steps.verify, failing = failingSwaps, counter = Counter(), file = lockFile
        var steps = steps!
        // 从核对到对调一直拿着锁，这时起来的一份占不到。
        steps.verify = { #expect(isTaken(file)); try await verify($0, $1) }
        steps.swap = { a, b in #expect(isTaken(file)); if failing.contains(counter.next()) { throw POSIXError(.EPERM) }; try swap(a, b) }
        let replacer = UpdateReplacer(place: place, edition: "0.2.0-2", handover: handover, patience: patience ?? (mode == .arrives ? .seconds(20) : .milliseconds(400)), steps: steps)
        async let outcome = replacer.install(staged, through: relaunch)
        // 系统来问一次，与 `AppDelegate.applicationShouldTerminate` 相同。
        var isDone = false
        let system = Task {
            while quits == 0, !isDone { try? await Task.sleep(for: .milliseconds(1)) }
            guard quits > 0 else { return true }
            if asks, relaunch.begin() { isLeaving = await relaunch.finish() == nil }
            relaunch.quitReturned()
            return true
        }
        let result = await outcome
        isDone = true
        _ = await system.value
        return result
    }
    /// 这一份接着就退出。
    private(set) var isLeaving = false
    /// 只结束自己开的。
    func stopChildren() { for child in children where child.isRunning { kill(child.processIdentifier, SIGKILL); child.waitUntilExit() } }
}
private nonisolated func isTaken(_ lock: URL) -> Bool { InstanceLock(at: lock) == nil }
private final class Counter: @unchecked Sendable {
    private let lock = NSLock(); private var count = 0
    func next() -> Int { lock.withLock { count += 1; return count } }
}

@MainActor @Suite(.serialized) final class 替换与退回 {
    private let folder = temporaryFolder()
    private var bench: Bench!
    init() throws { bench = try Bench(folder) }
    isolated deinit { bench.stopChildren(); Bench.forgetModels(); try? FileManager.default.removeItem(at: folder) }
    private let new = AppVersion("0.3.0")!

    // MARK: 四条主路（A5）

    @Test func 对调_打开_报到_旧的退出() async throws {
        #expect(await bench.install() == .replaced)
        #expect(bench.log == ["撤键 0.2.0", "放锁 0.3.0", "开新的 0.3.0"] && bench.isLeaving)
        #expect(bench.installed == "0.3.0" && bench.running.count == 1 && bench.version(at: bench.staged.app) == "0.2.0")
        // 新版启动后收拾：换下来的旧包删掉，没有话要说。
        let ticket = try #require(bench.tickets.first?.split(separator: ".").first).description
        #expect(bench.handover.settle(as: "0.3.0-3", keeping: .init(token: ticket, edition: "0.3.0-3")) == (true, nil) && bench.tickets.count == 1)
        UpdateDisk.remove(UpdateDisk.leftovers(beside: bench.place.app, downloads: bench.place.downloads))
        #expect(bench.installed == "0.3.0" && !FileManager.default.fileExists(atPath: bench.staged.app.path) && bench.copies.isEmpty)
        // 再启动一次才删掉报到用的那张，之后就什么都不剩。
        #expect(bench.handover.settle(as: "0.3.0-3", keeping: nil) == (true, nil) && bench.handover.settle(as: "0.3.0-3", keeping: nil) == (false, nil))
    }
    @Test(arguments: [FakeProgram.Mode.quits, .hangs, .late]) func 没报到_先确定它不在了_再换回来(mode: FakeProgram.Mode) async throws {
        bench.mode = mode
        #expect(await bench.install() == .failed(.rolledBack(new)) && bench.isLeaving)
        #expect(bench.log == ["撤键 0.2.0", "放锁 0.3.0", "开新的 0.3.0", "拿锁 0.3.0", "放锁 0.2.0", "开旧的 0.2.0"])
        #expect(bench.installed == "0.2.0" && bench.running.isEmpty && bench.tickets.isEmpty && !bench.isLocked)
        #expect(bench.notice() == UpdateNotice(reason: .rolledBack, version: "0.3.0", kept: "0.2.0-2", package: nil) && bench.notice() == nil)   // 只说一次
    }
    @Test func 系统说没开成_不等满时间就换回来() async {
        bench.opensNew = false
        let start = ContinuousClock.now
        #expect(await bench.install(patience: .seconds(20)) == .failed(.rolledBack(new)) && ContinuousClock.now - start < .seconds(10))
        #expect(bench.installed == "0.2.0")
    }
    @Test(arguments: [ActionError.cancelled, .busy("x", nil)]) func 收尾被拒_不替换_还能再来(reason: ActionError) async {
        bench.refusal = reason
        bench.steps.isSameVolume = { _, _ in false }
        #expect(await bench.install() == .postponed && !bench.isLeaving)
        #expect(bench.log.isEmpty && bench.installed == "0.2.0" && bench.isLocked && bench.copies.isEmpty && bench.tickets.isEmpty)
        #expect(bench.version(at: bench.staged.app) == "0.3.0")
        bench.refusal = nil; bench.quits = 0
        #expect(await bench.install() == .replaced && bench.installed == "0.3.0")
    }
    @Test func 系统没来问就回来了_也当作没做_不影响以后的退出() async {
        bench.asks = false
        #expect(await bench.install() == .postponed && bench.log.isEmpty && bench.installed == "0.2.0" && bench.isLocked)
        #expect(bench.relaunch.begin())
        #expect(await bench.relaunch.finish() == nil && bench.log.isEmpty)
    }
    @Test func 正在问退出_或已点了重新打开时_不算() async {
        bench.relaunch.request()
        #expect(await bench.relaunch.request(replacing: { Issue.record("不该走到这里"); return .replaced }) == .postponed)
        #expect(bench.relaunch.begin())
        #expect(await bench.relaunch.request(replacing: { Issue.record("不该走到这里"); return .replaced }) == .postponed)
        #expect(await bench.relaunch.finish() == nil && bench.log == ["撤键 0.2.0", "让锁 0.2.0", "重新打开 0.2.0"])
    }

    // MARK: 不同的磁盘卷

    @Test(arguments: [FakeProgram.Mode.arrives, .quits]) func 不同卷先拷到旁边_换的是拷来的那一份(mode: FakeProgram.Mode) async {
        bench.mode = mode; bench.steps.isSameVolume = { _, _ in false }
        let outcome = await bench.install()
        #expect(bench.version(at: bench.staged.app) == "0.3.0")   // 下载的那一份没动
        if mode == .arrives {
            #expect(outcome == .replaced && bench.installed == "0.3.0" && bench.copies.count == 1)   // 里面是旧包，由新版删
            UpdateDisk.remove(UpdateDisk.leftovers(beside: bench.place.app, downloads: nil))
        } else { #expect(outcome == .failed(.rolledBack(new)) && bench.installed == "0.2.0") }
        #expect(bench.copies.isEmpty)
    }

    // MARK: 每一步出错

    /// 退出之前出的错：什么都没停，照常运行，临时的东西清掉。
    @Test(arguments: [("拷", UpdateFailure.replaceDenied), ("磁盘满", .diskFull(needs: 4000)), ("拷完核对", .rejected(AppVersion("0.3.0")!)), ("写实", .replaceDenied), ("交接目录", .replaceDenied), ("位置", .replaceDenied)])
    func 退出之前出错_照常运行(step: String, failure: UpdateFailure) async throws {
        bench.steps.isSameVolume = { _, _ in false }
        switch step {
        case "拷": bench.steps.copy = { _, _ in throw POSIXError(.EACCES) }
        case "磁盘满": bench.steps.copy = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        case "拷完核对": bench.steps.verify = { _, _ in throw UpdateError.wrongPackage }
        case "写实": bench.steps.flush = { _ in throw POSIXError(.EIO) }
        case "交接目录": try Data().write(to: bench.handover.folder); try #require(chmod(folder.path, 0o500) == 0)
        default: try #require(chmod(bench.place.app.deletingLastPathComponent().path, 0o500) == 0)
        }
        let outcome = await bench.install()
        _ = chmod(folder.path, 0o700); _ = chmod(bench.place.app.deletingLastPathComponent().path, 0o700)
        #expect(outcome == .failed(failure) && bench.quits == 0 && bench.log.isEmpty && bench.isLocked)
        #expect(bench.installed == "0.2.0" && bench.copies.isEmpty && bench.version(at: bench.staged.app) == "0.3.0")
    }
    @Test(arguments: [false, true]) func 系统不让对调_原位置不变_重新打开旧版_新版本还能在访达里找到(isCopied: Bool) async {
        bench.failingSwaps = [1]; bench.steps.isSameVolume = { _, _ in !isCopied }
        #expect(await bench.install() == .failed(.replaceDenied) && bench.isLeaving)
        #expect(bench.log == ["撤键 0.2.0", "放锁 0.2.0", "开旧的 0.2.0"] && bench.installed == "0.2.0")
        #expect(bench.copies.isEmpty && bench.tickets.isEmpty && bench.version(at: bench.staged.app) == "0.3.0")
        #expect(bench.notice() == UpdateNotice(reason: .denied, version: "0.3.0", kept: "0.2.0-2", package: bench.staged.app))
    }
    @Test func 等用户答话时包被改过_不装() async throws {
        let extra = bench.staged.app.appending(path: "Contents/Resources/多出来的.txt")
        let flush = bench.steps.flush
        bench.steps.flush = { try flush($0); try Data("x".utf8).write(to: extra) }   // 准备好之后才改
        #expect(await bench.install() == .failed(.rejected(new)) && bench.installed == "0.2.0")
        #expect(bench.log.last == "开旧的 0.2.0" && bench.notice()?.reason == .rejected)
    }
    @Test func 换不回来_原位置是完整的新版_提示并指出旧版在哪() async {
        bench.mode = .quits; bench.failingSwaps = [2]
        #expect(await bench.install() == .failed(.replaceDenied) && bench.isLeaving)
        #expect(bench.installed == "0.3.0" && bench.log.suffix(4) == ["拿锁 0.3.0", "放锁 0.3.0", "选中旧版 0.3.0", "提示去打开旧版 0.3.0"])
        #expect(bench.revealed == [bench.staged.app] && bench.version(at: bench.staged.app) == "0.2.0" && !bench.isLocked)
        #expect(bench.notice(as: "0.3.0-3") == nil)   // 新版以后起来了，不能对它说「已退回」
    }
    @Test func 新版结束不掉_不换回来_不开旧版() async {
        bench.mode = .late; bench.steps.stop = { _ in false }
        #expect(await bench.install() == .failed(.replaceDenied))
        #expect(bench.installed == "0.3.0" && bench.log.last == "提示去打开旧版 0.3.0" && !bench.log.contains { $0.hasPrefix("开旧的") } && bench.revealed == [bench.staged.app])
    }
    @Test func 旧版也没打开_提示一次_自己打开后仍看得到原因() async {
        bench.mode = .quits; bench.opensOld = false
        #expect(await bench.install() == .failed(.rolledBack(new)))
        #expect(bench.installed == "0.2.0" && bench.log.suffix(2) == ["开旧的 0.2.0", "提示 0.2.0"] && bench.notice()?.reason == .rolledBack)
    }

    /// 等报到的那段时间旧包没人看着。
    @Test func 旧包被改过_不换回去_被删了_也不叫人去打开它() async throws {
        bench.mode = .quits
        let old = bench.staged.app
        bench.beforeNew = { try? Data("x".utf8).write(to: old.appending(path: "Contents/Resources/多出来的.txt")) }
        #expect(await bench.install() == .failed(.replaceDenied) && bench.installed == "0.3.0" && bench.revealed == [old] && bench.log.last == "提示去打开旧版 0.3.0")

        bench = try Bench(folder.appending(path: "再来")); bench.mode = .quits
        let gone = bench.staged.app
        bench.beforeNew = { try? FileManager.default.removeItem(at: gone) }
        #expect(await bench.install() == .failed(.replaceDenied) && bench.installed == "0.3.0" && bench.revealed.isEmpty && bench.log.last == "提示 0.3.0")
    }

    // MARK: 锁

    @Test(arguments: [1, 20]) func 新版刚没时锁晚一点才放开_仍然换回来(times: Int) async {
        bench.mode = .late
        bench.beforeNew = { [bench] in bench!.lateLocks = times }
        #expect(await bench.install() == .failed(.rolledBack(new)) && bench.installed == "0.2.0" && bench.log.last == "开旧的 0.2.0" && bench.running.isEmpty)
    }
    @Test(arguments: [false, true]) func 退出时已经另有一份在运行_不对调_不留下什么(isCopied: Bool) async {
        bench.steps.isSameVolume = { _, _ in !isCopied }
        let flush = bench.steps.flush
        bench.steps.flush = { [bench] in try flush($0); DispatchQueue.main.sync { MainActor.assumeIsolated { bench!.occupy() } } }
        #expect(await bench.install() == .failed(.replaceDenied) && bench.isLeaving)
        #expect(bench.log == ["撤键 0.2.0"] && bench.installed == "0.2.0" && bench.version(at: bench.staged.app) == "0.3.0")
        #expect(bench.copies.isEmpty && bench.tickets.isEmpty && bench.notice() == nil)
    }
    /// 让出锁之后用户自己又开了一份，它抢先占住锁：不结束它，也不从它底下把包换走。
    /// 它是平常启动，会把票和旁边的旧包当成剩下的清掉；我们打开的那份占不到锁，自己退出。
    @Test(arguments: [false, true]) func 对调之后用户又开了一份_留着它(cleans: Bool) async throws {
        bench.steps.isSameVolume = { _, _ in false }
        var own: pid_t?
        bench.beforeNew = { [bench] in
            own = try? await bench!.openAnother()
            guard cleans else { return }
            _ = bench!.handover.settle(as: "0.3.0-3", keeping: nil)
            UpdateDisk.remove(UpdateDisk.leftovers(beside: bench!.place.app, downloads: nil))
        }
        let start = ContinuousClock.now
        #expect(await bench.install() == .replaced && bench.installed == "0.3.0" && ContinuousClock.now - start < .seconds(15))   // 不等满时间
        #expect(own != nil && bench.running.map(\.processIdentifier) == [own] && bench.log.last == "开新的 0.3.0" && bench.copies.isEmpty && bench.tickets.isEmpty)
    }

    // MARK: 不误认

    @Test func 只认这一次的记号与版本() throws {
        let handover = bench.handover, first = try handover.issue(for: "0.3.0-3")
        #expect(!handover.arrive(.init(token: first.token, edition: "0.3.0-4")) && !handover.arrive(.init(token: UUID().uuidString, edition: "0.3.0-3")) && !handover.hasArrived(first))
        #expect(handover.stage(of: first) == .awaited && handover.arrive(first) && handover.hasArrived(first) && !handover.arrive(first))
        let second = try handover.issue(for: "0.3.0-3")                           // 上一次留下的不算
        #expect(second.token != first.token && !handover.hasArrived(second))
        #expect(!handover.revoke(second) && handover.stage(of: second) == .revoked && !handover.arrive(second))   // 撤了就报不了到
        let third = try handover.issue(for: "0.3.0-3")
        #expect(handover.arrive(third) && handover.revoke(third))                 // 报了到就撤不了
    }
    /// 系统设置里的「退出并重新打开」可能照原来的参数再开一份，那时票早就用过了。
    @Test func 用过的票再带着启动_算平常启动_来晚的仍然不行() throws {
        let handover = bench.handover, ticket = try handover.issue(for: "0.3.0-3")
        #expect(handover.arrive(ticket) && handover.settle(as: "0.3.0-3", keeping: ticket).hadUpdate)
        for _ in 0..<2 { #expect(handover.stage(of: ticket) == .used); _ = handover.settle(as: "0.3.0-3", keeping: ticket) }
        let next = try handover.issue(for: "0.4.0-4")                             // 又准备更新，但退出被拦下了
        _ = handover.revoke(next)
        #expect(handover.stage(of: ticket) == .used && handover.stage(of: next) == .revoked)
        _ = handover.settle(as: "0.3.0-3", keeping: nil)                          // 不带票的启动把它清掉
        #expect(handover.stage(of: ticket) == .revoked && bench.tickets.isEmpty)
    }
    @Test func 参数带横线_认得出_乱写的不认() {
        let ticket = UpdateHandover.Ticket(token: UUID().uuidString, edition: "0.3.0-3")
        #expect(ticket.argument == "--update-ticket=" + ticket.token)             // 新旧两版之间的约定，不能改
        #expect(UpdateHandover.token(in: ["Popdo", "--show-general", ticket.argument]) == ticket.token)
        #expect(UpdateHandover.token(in: ["Popdo", "--update-ticket=../../x", "--update-ticket="]) == nil && UpdateHandover.token(in: CommandLine.arguments) == nil)
    }
    @Test func 进程只认带着这一次参数的_卡住的也能结束() async throws {
        bench.mode = .hangs
        let mine = "--update-ticket=\(UUID().uuidString)", pid = try bench.launch([mine], lock: folder.appending(path: "a")), other = try bench.launch(["--update-ticket=\(UUID().uuidString)"], lock: folder.appending(path: "b"))
        #expect(await eventually { UpdateProcess.isOurs(pid, mine) } && UpdateProcess.all(mine) == [pid] && !UpdateProcess.isOurs(other, mine))
        #expect(await UpdateProcess.stop(mine, patience: .milliseconds(300)))
        #expect(bench.running.map(\.processIdentifier) == [other] && !UpdateProcess.isOurs(pid, mine))
        #expect(UpdateProcess.all("--update-ticket=\(UUID().uuidString)").isEmpty)
    }

    // MARK: 磁盘与位置

    @Test func 代码哈希认得出多了缺了改了() throws {
        let app = bench.place.app, text = app.appending(path: "Contents/Resources/字.txt"), before = try #require(UpdateDisk.codeHash(of: app))
        #expect(UpdateDisk.codeHash(of: app) == before && UpdateDisk.codeHash(of: bench.staged.app) != before)
        let content = try Data(contentsOf: text)
        try Data("改".utf8).write(to: text); #expect(UpdateDisk.codeHash(of: app) == nil)
        try FileManager.default.removeItem(at: text); #expect(UpdateDisk.codeHash(of: app) == nil)
        try content.write(to: text); #expect(UpdateDisk.codeHash(of: app) == before)
        #expect(UpdateDisk.codeHash(of: folder.appending(path: "没有")) == nil)
    }
    @Test func 对调被拒时两边都不动() throws {
        let missing = folder.appending(path: "没有/Popdo.app")
        #expect(throws: POSIXError.self) { try UpdateDisk.swap(bench.place.app, missing) }
        #expect(bench.installed == "0.2.0")
        try #require(chmod(bench.place.app.deletingLastPathComponent().path, 0o500) == 0)
        #expect(throws: POSIXError.self) { try UpdateDisk.swap(bench.place.app, bench.staged.app) }
        _ = chmod(bench.place.app.deletingLastPathComponent().path, 0o700)
        #expect(bench.installed == "0.2.0" && bench.version(at: bench.staged.app) == "0.3.0")
    }
    @Test func 只清自己留下的() throws {
        let beside = bench.place.app.deletingLastPathComponent(), copy = try UpdateDisk.copy(bench.staged.app, beside: bench.place.app)
        #expect(bench.version(at: copy) == "0.3.0" && bench.copies.count == 1)
        for name in ["别的.app", ".popdo-update-我的"] { try FileManager.default.createDirectory(at: beside.appending(path: name), withIntermediateDirectories: true) }
        UpdateDisk.discardCopy(bench.staged.app)                                  // 不是拷的，不动
        #expect(bench.version(at: bench.staged.app) == "0.3.0")
        UpdateDisk.remove(UpdateDisk.leftovers(beside: bench.place.app, downloads: nil))
        #expect(Set(bench.copies) == ["别的.app", ".popdo-update-我的"] && bench.installed == "0.2.0" && bench.version(at: bench.staged.app) == "0.3.0")
    }
    @Test func 哪些位置不能替换() throws {
        let app = bench.place.app, downloads = bench.place.downloads, files = FileManager.default
        func can(_ app: URL, _ volume: UpdatePlace.Volume? = .init()) -> Bool { UpdatePlace(app: app, downloads: downloads, volume: { _ in volume }).canReplace }
        #expect(bench.place.canReplace && can(app))                               // 前一个问的是真的磁盘
        #expect(!can(app, nil) && !can(app, .init(isReadOnly: true)) && !can(app, .init(isDiskImage: true)) && !can(app, .init(canSwap: false)))
        #expect(!can(folder.appending(path: "没有/Popdo.app")))
        // 改过名的、链接、从临时转移的位置与下载目录里打开的。
        let places = ["Popdo 2.app", "AppTranslocation/7F/d/Popdo.app", ".popdo-update-\(UUID().uuidString)/Popdo.app"].map { folder.appending(path: $0) }
        for place in places { try files.createDirectory(at: place, withIntermediateDirectories: true); #expect(!can(place), "\(place.path)") }
        let link = folder.appending(path: "链接/Popdo.app")
        try files.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.createSymbolicLink(at: link, withDestinationURL: app)
        #expect(!can(link) && !can(bench.staged.app))
        #expect(!UpdatePlace(app: app, downloads: downloads).isStray && UpdatePlace(app: bench.staged.app, downloads: downloads).isStray && UpdatePlace(app: places[2], downloads: downloads).isStray)
        // 上一级写不进去，应用自己写不进去（别人装的）。
        for locked in [app.deletingLastPathComponent(), app] {
            try #require(chmod(locked.path, 0o500) == 0)
            #expect(!can(app)); _ = chmod(locked.path, 0o700)
        }
        #expect(can(app))
    }
    @Test func 正式的交接位置没有变() {
        #expect(AppDelegate.handoverFolder.path == URL.homeDirectory.path + "/Library/Application Support/local.popdo.app/Update")   // 新旧两版都要找得到
        #expect(AppDelegate.updatePlace.downloads.path == AppDelegate.caches.path + "/Updates")
    }
}
