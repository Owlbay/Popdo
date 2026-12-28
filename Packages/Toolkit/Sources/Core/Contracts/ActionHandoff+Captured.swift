extension ActionHandoff {
    /// 截图复制或保存成功之后调用：把图交给 `.captured` 入口上的每个动作各一份，不等结果。
    /// 有没有人接、接得成不成，都不影响发起方；调用返回后发起方即可释放自己的图、关掉来源。
    /// - Parameter owner: 发起方。交出去的那几份在接收方返回前记在它名下，它停用时立即放掉。
    public func announceCaptured(_ image: ImageRef, from owner: Owner, target: ScreenTarget? = nil) {
        for action in actions(at: .captured, for: .image, target: target) {
            // 只有发起方已经停用或图已经放掉时才复制不出来，后面的也一样。
            guard let copy = try? image.transferred(to: owner) else { return }
            // 接收方可能迟迟不返回；发起方停用时不能还占着这一份，否则会算作释放失败。
            let revocation = owner.onRevoke { copy.release() }
            Task {
                defer { copy.release(); revocation.cancel() }
                let output = try? await perform(action.id, at: .captured, input: .image(copy), version: nil, target: target)
                output?.release()
            }
        }
    }
}
