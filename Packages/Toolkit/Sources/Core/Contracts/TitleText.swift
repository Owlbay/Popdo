extension String {
    /// 标题去掉末尾的省略号，放进句子里用。译文里也可能写成三个点。
    public var withoutEllipsis: String {
        for mark in ["…", "..."] where hasSuffix(mark) { return String(dropLast(mark.count)) }
        return self
    }
}
