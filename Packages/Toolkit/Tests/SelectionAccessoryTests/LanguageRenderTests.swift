import AppKit
@testable import CaptureShot
import Contracts
@testable import Selection
import StillCapture
import SwiftUI
import Testing
import ToolkitTestSupport

private let shot = "Packages/Toolkit/Sources/Plugins/Capture/Shot", selection = "Packages/Toolkit/Sources/Services/Selection"

/// 截图的工具栏与状态浮条，选区里的提示（选区自己的测试目标要屏幕，所以画在这里）。写法见 `Verification/Languages/README.md`。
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

    private static let hints: [(String, ActiveSelection.Hint)] = [("框选", .region), ("圈住控件", .caught), ("点窗口", .window), ("没有窗口", .noWindow), ("用键盘", .keys), ("到边了", .edge), ("一块屏幕", .oneScreen), ("窗口关了", .windowClosed)]
    /// 选区很窄、贴着屏幕右边。1024 × 640 是还在卖的机型里能调到的最小一档。
    @Test func 提示条() throws {
        let screen = SelectionScreen(display: .init(id: 1, uuid: "屏", pixelWidth: 2048, pixelHeight: 1280, scale: 2), frame: CGRect(x: 0, y: 0, width: 1024, height: 640))
        for (name, hint) in Self.hints {
            #expect(try Gallery.draw("SelectionAccessoryTests-\(name)", from: [selection]) {
                let view = OverlayView(screen: screen, picture: nil)
                view.scene = .init(selection: CGRect(x: 1960, y: 320, width: 60, height: 500), label: Words(main: ActiveSelection.text(CGSize(width: 60, height: 500))), hint: hint.text)
                return Offscreen.host(view, width: 1024, height: 640)
            } == [])
        }
        #expect(try Gallery.draw("SelectionAccessoryTests-没选中的屏幕", from: [selection], made: ["Built-in Display"]) {
            let view = OverlayView(screen: screen, picture: nil)
            view.scene = .init(kind: .display, label: Words(main: "Built-in Display", detail: "2048 × 1280"))
            return Offscreen.host(view, width: 1024, height: 640)
        } == [])
    }
}
