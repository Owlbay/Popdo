@testable import Selection
import Testing
import Words

/// 选区提示条的英文，在中文下直接查表。
@MainActor @Suite struct 提示条的英文 {
    private static let hints: [ActiveSelection.Hint] = [.region, .caught, .window, .noWindow, .keys, .edge, .oneScreen, .windowClosed]
    private func english(_ chinese: String) -> String? { chinese.isEmpty ? "" : name(.init(chinese), in: .module).others.first }

    /// 用词表第 2 节：提示只大写句首。「Esc to Cancel」是表里定死的一条。
    @Test func 只大写句首() throws {
        for hint in Self.hints {
            for text in try [#require(english(hint.text.main)), #require(english(hint.text.detail))] {
                for part in text.components(separatedBy: " · ") where part != "Esc to Cancel" {
                    #expect(!part.split(separator: " ").dropFirst().contains { $0.first!.isUppercase }, "\(part)")
                }
            }
        }
    }
    /// 滚轮换的是圈住控件还是窗口，⌥ 才是改尺寸。
    @Test func 滚轮不说成调整大小() throws {
        let wheel = try #require(english(ActiveSelection.Hint.caught.text.detail)), keys = try #require(english(ActiveSelection.Hint.keys.text.main))
        #expect(wheel.contains("Scroll") && !wheel.lowercased().contains("resize") && keys.contains("⌥ to resize"))
    }
}
