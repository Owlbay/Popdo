import Darwin

/// 别的应用的菜单从这里读，测试换成假的菜单树。每个方法都会等对方回应，不在主线程上调用。
protocol MenuTree: Sendable {
    associatedtype Element
    /// 有没有「辅助功能」权限。只查，不得弹出授权窗。
    var isAllowed: Bool { get }
    func menuBar(of pid: pid_t, timeout: Duration) throws(MenuFailure) -> Element
    /// 一次取回一个元素的全部内容，免得每样各等一回。
    func read(_ element: Element, timeout: Duration) throws(MenuFailure) -> MenuNode<Element>
}

/// 对方没有按时回应，或元素已经不在。
struct MenuFailure: Error {}

/// 菜单栏、菜单、菜单项都用它，没有的就空着。
struct MenuNode<Element> {
    var title: String?
    var character: String?
    var keyCode: Int?
    /// 菜单画在右侧的符号编号，见 Menus.h 的 `kMenu…Glyph`。
    var glyph: Int?
    var modifiers: Int?
    /// 读的那一刻能不能用。
    var isEnabled: Bool?
    var children: [Element] = []
}
