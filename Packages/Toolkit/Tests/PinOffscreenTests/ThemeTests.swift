import AppKit
@testable import CapturePin
import Contracts
@_spi(Appearance) import Look
import Testing
@_spi(Appearance) import ToolkitTestSupport

@MainActor @Suite struct 贴图换主题 {
    private func bytes(_ image: CGImage) -> Data { image.dataProvider!.data! as Data }

    /// 先按默认主题建好、画过再换到暖色，与直接按暖色建的逐像素相同（规格 C11）。
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func 贴图下沿的提示跟得上(_ look: NSAppearance.Name) {
        for isError in [false, true] {
            func stage() -> Offscreen { .host(PinToast.plate(isError ? "没有保存" : "已复制", isError: isError), look) }
            themed {
                let old = stage(), before = bytes(old.image())
                themed(.all[1]) {
                    old.follow()
                    #expect(bytes(old.image()) == bytes(stage().image()) && bytes(old.image()) != before)
                }
            }
        }
    }
    /// 存出的图不随主题、外观变（规格 C12）。
    @Test func 文字贴图存成的图在各主题下逐像素相同() throws {
        let owner = Owner(component: "capture.pin", ledger: Ledger()), rows = [TextPage.Row(text: "The build failed.", translation: "构建失败。"), .init(text: "Retry later.", translation: "请稍后重试。")]
        var images: Set<Data> = [], thumbnails: Set<Data> = []
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            for theme in Theme.all {
                try themed(theme) {
                    var made = Result<ImageRef, ActionError>.failure(.cancelled), small: CGImage?
                    NSAppearance(named: look)!.performAsCurrentDrawingAppearance {
                        let page = TextPage(rows, width: TextPage.naturalWidth(rows))
                        made = Result { () throws(ActionError) in try page.image(owner: owner) }
                        small = page.thumbnail(within: CGSize(width: 120, height: 80))
                    }
                    let image = try made.get(); defer { image.release() }
                    images.insert(bytes(try image.cgImage())); thumbnails.insert(bytes(try #require(small)))
                }
            }
        }
        #expect(images.count == 1 && thumbnails.count == 1)
    }
}

/// 贴图下沿那一条提示，窗口从不显示。
@MainActor @Suite struct 贴图下沿的提示 {
    private func measure(_ text: String) throws -> (label: CGRect, height: CGFloat, lines: CGFloat) {
        let plate = PinToast.plate(text, isError: true), page = Offscreen.host(plate)
        page.layOut()
        func find(_ view: NSView) -> NSTextField? { (view as? NSTextField) ?? view.subviews.lazy.compactMap(find).first }
        let label = try #require(find(plate)), line = NSTextField(labelWithString: "字")
        line.font = label.font
        return (label.convert(label.bounds, to: plate), plate.bounds.height, (label.frame.height / line.intrinsicContentSize.height).rounded())
    }
    @Test func 折成两行时字离上下边至少六点_一行照旧() throws {
        let one = try measure("没有保存"), two = try measure("Permission needed. Allow it in System Settings > Privacy & Security.")
        #expect(one.lines == 1 && two.lines == 2)
        #expect(two.label.minY >= 6 && two.height - two.label.maxY >= 6, "\(two)")
        #expect(two.height > one.height, "\(one) \(two)")
    }
}
