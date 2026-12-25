import AppKit
import Look
import SwiftUI
import Testing
import ToolkitTestSupport

private let look = "Packages/Toolkit/Sources/Shared/Look"

/// 别的目标照这个写：套件叫「各语言出图」，界面名前面带测试目标的名字。用 `Verification/Languages/shots.sh` 跑，平时跳过。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    /// 只画字是控件自己带的那几样；字由使用方传进来的，在使用方那里看。转圈的每次停的格不一样，比不了，不画。
    @Test func 控件自己的字() throws {
        #expect(try Gallery.draw("LookTests-进度", from: [look]) { Offscreen.host(StatusStrip(.init(.progress(0.4), "40%"))) } == [])
        #expect(try Gallery.draw("LookTests-没有快捷键", from: [look]) { Offscreen.host(ShortcutCap(action: "speech.dictate").padding(12)) } == [])
        #expect(try Gallery.draw("LookTests-表单", from: [look], made: ["DeepL", "Key", "Application ID", "Rejected"]) {
            Offscreen.host(FormSheet("DeepL") {
                FieldRow("Key", failure: "Rejected") { Color.clear.frame(height: 28) }
                FieldRow("Application ID") { Color.clear.frame(height: 28) }
            } footer: { EmptyView() }.background(.page))
        } == [])
    }
}
