import Contracts
import Updates

/// 「重新打开」：就是一次正常退出，收尾成功后先开新的一份，旧的再走。次序写死，见 specs/multilingual/spec.md 第 4 节。
/// 收尾成功就没有回头路：组件都停了，再收尾只会说忙。所以新的开没开成，旧的都要退出，也不把键和锁拿回来。
/// 更新也走这里，只是「开新的一份」换成「替换」，见 specs/about-update/spec.md 第 5 节。
@MainActor final class Relaunch {
    /// 新的一份带着它启动，直接停在「设置 › 通用」。不存盘，只管那一次。
    static let argument = "--show-general"

    struct Steps {
        /// 走一次正常退出，它会回到 `begin` 与 `finish`。
        var quit: () -> Void
        /// 询问、保存、收尾。返回空即可以退出。
        var prepare: () async -> ActionError?
        /// 撤下全部全局键，领着凭据期间不放回。它们是独占的，新的一份去注册会被拒，并一直记成冲突。
        var withdrawKeys: () -> Subscription
        var yieldLock: () -> Void
        /// 开新的一份，返回开成没有。
        var open: () async -> Bool
        var tellFailure: () async -> Void
    }
    /// 收尾之后接着做什么，没有就只是退出。
    private enum Wish { case reopen, replace(() async -> UpdateOutcome, CheckedContinuation<UpdateOutcome, Never>) }
    private let steps: Steps
    private var wish: Wish?, isQuitting = false
    private var keys: Subscription?
    init(_ steps: Steps) { self.steps = steps }

    /// 正在问退出时再点不算，免得记号挂到那一轮上；连点两次只做一次。
    func request() {
        guard wish == nil, !isQuitting else { return }
        wish = .reopen
        steps.quit()
    }
    /// 更新：收尾成功后做 `work`，由它替换并打开新的一份。键已经撤下，锁还拿着，由 `work` 在打开之前让出：
    /// 对调时锁一空，用户再开的一份就会挤进来。没走到那一步就是 `.postponed`，一切照旧。
    /// 做到了 `work`，不论结果如何这一份都随后退出。
    func request(replacing work: @escaping () async -> UpdateOutcome) async -> UpdateOutcome {
        guard wish == nil, !isQuitting else { return .postponed }
        return await withCheckedContinuation { answer in
            wish = .replace(work, answer)
            steps.quit()
        }
    }
    /// 系统来问能不能退出，不论从哪里点的。返回 false：已经在问，不另开一轮，否则第二轮的答复会把第一轮也一起取消。
    func begin() -> Bool {
        guard !isQuitting else { return false }
        isQuitting = true
        return true
    }
    /// 收尾，点过「重新打开」就接着开新的一份。返回空即可以退出，否则是留下来的原因，一切照旧。
    func finish() async -> ActionError? {
        let reason = await steps.prepare(), wish = wish
        self.wish = nil
        if let reason { isQuitting = false; Self.postpone(wish); return reason }
        guard let wish else { return nil }
        keys = steps.withdrawKeys()
        switch wish {
        case .reopen:
            steps.yieldLock()
            if await !steps.open() { await steps.tellFailure() }
        case .replace(let work, let answer): answer.resume(returning: await work())
        }
        return nil
    }
    /// 退出的调用回来了。有提示窗贴着窗口时，系统不来问就作罢：去掉记号，免得以后的普通退出又开一份。
    func quitReturned() {
        guard !isQuitting else { return }
        Self.postpone(wish)
        wish = nil
    }
    private static func postpone(_ wish: Wish?) { if case .replace(_, let answer) = wish { answer.resume(returning: .postponed) } }
}
