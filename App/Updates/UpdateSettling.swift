import Updates

extension UpdateModel {
    /// 启动时了结上一次更新：没装成的原因报进来，用不着的下载清掉。
    /// - Parameters:
    ///   - hadUpdate: 交接目录里有没有东西，与 `notice` 一起取自 `UpdateHandover.settle`。
    ///   - hasJustArrived: 这一份就是刚换上的新版。
    ///   - isStray: 这一份是从下载目录或临时位置打开的。
    func settle(hadUpdate: Bool, notice: UpdateNotice?, hasJustArrived: Bool, isStray: Bool) {
        if let notice { report(notice) }
        // 从下载目录里打开的，清了会删掉自己。刚换上的，旧版还在从那里退出，由 `AppDelegate` 等一会儿再删。
        guard !isStray, !hasJustArrived else { return }
        // 有过更新却没留话：可能是半路断了，也可能旧版正等着另一份报到，那里放着它要换回去的旧包。留到下次启动再清。
        guard !hadUpdate || notice != nil else { return }
        clearLeftovers()   // 要给用户看的那一份，模型自己会留着
    }
    private func report(_ notice: UpdateNotice) {
        switch notice.reason {
        case .denied: didFail(.replaceDenied, leaving: notice.package)
        case .rolledBack: if let version = AppVersion(notice.version) { didRollBack(from: version) }
        case .rejected: if let version = AppVersion(notice.version) { didFail(.rejected(version)) }
        }
    }
}
