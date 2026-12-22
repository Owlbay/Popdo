import Contracts

/// 只供断言终态：图像与文件一律视为不等。
extension Content: Equatable {
    public static func == (a: Content, b: Content) -> Bool {
        switch (a, b) {
        case (.empty, .empty): true
        case (.text(let x), .text(let y)): x == y
        default: false
        }
    }
}
