import AppKit
@testable import CaptureShot
import Contracts
import SwiftUI
import Testing
import ToolkitTestSupport

private let shot = "Packages/Toolkit/Sources/Plugins/Capture/Shot"

/// 截图的工具栏与状态浮条。写法见 `Verification/Languages/README.md`。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    /// 别的组件的动作名是这里造的，只在悬停提示与旁白里；`warning` 是系统给三角符号的名字，那张图标了不念。
    private let made = (Kit.markup + Kit.others + Kit.lives).map(\.1) + ["Esc", "磁盘已满", "warning"]

    /// 工具栏挪到一块够宽的底上画，挪过去它会按新宽度重排。
    private func page(_ table: Table) throws -> Offscreen {
        let bar = try #require(table.bar), room = NSView(frame: CGRect(x: 0, y: 0, width: 1280, height: 200))
        bar.removeFromSuperview()
        bar.translatesAutoresizingMaskIntoConstraints = false
        room.addSubview(bar)
        NSLayoutConstraint.activate([room.widthAnchor.constraint(equalToConstant: 1280), bar.leadingAnchor.constraint(equalTo: room.leadingAnchor, constant: 16),
                                     bar.topAnchor.constraint(equalTo: room.topAnchor, constant: 16), bar.bottomAnchor.constraint(equalTo: room.bottomAnchor, constant: -16)])
        return Offscreen.host(room, width: 1280)
    }
    private func draw(_ name: String, _ table: Table) throws {
        #expect(try Gallery.draw("SelectionAccessoryTests-截图\(name)", from: [shot], made: made) { try page(table) } == [])
    }

    @Test func 工具栏() async throws {
        let table = Table(width: 1280, with: Kit.self), task = try await table.open()
        try draw("工具栏", table)
        table.escape()
        await table.finish(task)
    }
    @Test(arguments: [("复制失败", ActionError.failed(.diskFull, "磁盘已满")), ("缺权限", .needsPermission(.screenCapture))])
    func 没成(_ name: String, _ error: ActionError) async throws {
        let table = Table(width: 1280, with: Kit.self), task = try await table.open()
        table.bench.clipboard.error = error
        table.enter()
        try #require(await eventually { table.isReady && table.bar?.status != nil })
        try draw(name, table)
        table.escape()
        await table.finish(task)
    }
    @Test func 又按了一次() async throws {
        let table = Table(width: 1280, with: Kit.self), task = try await table.open()
        let second = try table.bench.router.start(Invocation(action: "capture.shot.window", source: .hotkey))
        _ = await second.value
        try #require(await eventually { table.bar?.status != nil })
        try draw("先完成", table)
        table.escape()
        await table.finish(task)
    }
    /// 画不进界面的几句：清单里的简介、权限说明与固定按键。
    @Test func 清单里的字() throws {
        let manifest = ShotComponent.manifest, lines = [manifest.title, manifest.summary] + manifest.permissions.values + manifest.actions.map(\.title)
        #expect(try Gallery.draw("SelectionAccessoryTests-截图清单", from: [shot]) {
            Offscreen.host(VStack(alignment: .leading, spacing: 4) { ForEach(Array(lines.enumerated()), id: \.offset) { Text(verbatim: $0.element) } }.padding(16).frame(width: 640, alignment: .leading))
        } == [])
    }
}
