import AppKit
@_spi(Appearance) import Look
@testable import Selection
import Testing
@_spi(Appearance) import ToolkitTestSupport

@MainActor @Suite struct 选区换主题 {
    /// 先按默认主题建好、画过再换到暖色，与直接按暖色建的逐像素相同（规格 C11）。
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func 小牌子与放大镜跟得上(_ look: NSAppearance.Name) {
        let pieces: [(name: String, make: () -> Offscreen)] = [
            ("尺寸", { let badge = Badge(); badge.words = Words(main: "940 × 100", detail: "像素"); return .host(badge, width: badge.fittingSize.width, height: badge.fittingSize.height, look) }),
            ("改截这块", { let button = SwitchButton {}; return .host(button, width: button.fittingSize.width, height: button.fittingSize.height, look) }),
            ("放大镜", { let loupe = Loupe(); loupe.picture = TestImage.make(); loupe.point = CGPoint(x: 2, y: 3); return .host(loupe, width: Loupe.size.width, height: Loupe.size.height, look) }),
        ]
        func bytes(_ stage: Offscreen) -> Data { stage.image().dataProvider!.data! as Data }
        for piece in pieces {
            themed {
                let old = piece.make(), before = bytes(old)
                themed(.all[1]) {
                    old.follow()
                    let after = bytes(old)
                    #expect(after == bytes(piece.make()), "\(piece.name)没有跟上")
                    #expect(after != before, "\(piece.name)没有变")
                }
            }
        }
    }
}
