import AppKit
@testable import CaptureEditor
import Contracts
import Foundation
import Testing
import ToolkitTestSupport

extension 画布窗口 {
    /// 8K 图上的耗时。只在手动要求时运行，结果打印出来，不设通过线：机器忙闲差别很大。
    /// `EDITOR_SPEED=1 swift test -c release -Xswiftc -enable-testing --package-path Packages/Toolkit --filter 大图耗时`
    @MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["EDITOR_SPEED"] != nil)) struct 大图耗时 {
        let clock = ContinuousClock()
        private func report(_ name: String, _ samples: [Duration]) {
            let ms = samples.map { $0 / .milliseconds(1) }.sorted()
            print("耗时 \(name)：中位 \(String(format: "%.1f", ms[ms.count / 2])) ms，P95 \(String(format: "%.1f", ms[min(ms.count - 1, ms.count * 95 / 100)])) ms，最大 \(String(format: "%.1f", ms.last!)) ms，\(ms.count) 次")
        }
        /// 主线程两次喘气之间最长隔了多久。
        private func longestStall(during body: () async throws -> Void) async rethrows -> Duration {
            var last = clock.now, longest = Duration.zero
            let pulse = Task { while !Task.isCancelled { longest = max(longest, clock.now - last); last = clock.now; await Task.yield() } }
            try await body()
            pulse.cancel(); await pulse.value
            return longest
        }

        /// 与活动监视器的「内存」同一口径。
        private var megabytes: Int {
            var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
            _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
            return Int(info.phys_footprint >> 20)
        }

        @Test func 打开_拖动_涂抹_滚动_导出() async throws {
            let studio = Studio()
            let image = picture(7680, 4320) { context in
                for index in 0..<4000 {
                    context.setFillColor(CGColor(srgbRed: CGFloat(index % 7) / 7, green: CGFloat(index % 11) / 11, blue: CGFloat(index % 5) / 5, alpha: 1))
                    context.fill(CGRect(x: index * 397 % 7600, y: index * 211 % 4300, width: 60, height: 18))
                }
            }
            // 第一扇窗口要顺带加载 SwiftUI，先用小图开一次，与应用里的首次打开分开记。
            print("耗时 首次打开小图：\(try await longestStall { try await studio.open() } / .milliseconds(1)) ms（主线程最长停顿）")
            print("耗时 内存：打开 8K 图之前 \(megabytes) MB（含测试自己的一份原图）")
            let ref = try ImageRef(copying: image, scale: 2, owner: studio.bench.ledger.host)
            let start = clock.now
            let stall = try await longestStall { try await studio.bench.run("capture.editor.rectangle", from: .selectionToolbar, input: .image(ref)) }
            ref.release()
            let editor = try #require(studio.editors.last)
            print("耗时 打开：\((clock.now - start) / .milliseconds(1)) ms，其间主线程最长停顿 \(stall / .milliseconds(1)) ms")
            print("耗时 内存：打开之后 \(megabytes) MB")
            editor.window.setFrame(CGRect(x: 0, y: 0, width: 1680, height: 1040), display: true)
            let view = editor.view, canvas = editor.canvas
            func frame(_ body: () -> Void) -> Duration { clock.measure { body(); view.window!.displayIfNeeded(); CATransaction.flush() } }
            func drag(_ name: String, _ count: Int, _ point: (Int) -> (CGFloat, CGFloat)) {
                editor.mouse(.leftMouseDown, point(0).0, point(0).1)
                report(name, (1..<count).map { index in frame { editor.mouse(.leftMouseDragged, point(index).0, point(index).1) } })
                editor.mouse(.leftMouseUp, point(count - 1).0, point(count - 1).1)
            }
            _ = frame {}
            report("整屏重画（缩到窗口）", (0..<20).map { _ in frame { view.needsDisplay = true } })
            drag("拖出大矩形", 120) { (400 + CGFloat($0) * 50, 300 + CGFloat($0) * 30) }
            canvas.select(Tool.pen)
            drag("一笔画 3000 点", 3000) { (3800 + cos(CGFloat($0) / 40) * CGFloat($0), 2100 + sin(CGFloat($0) / 40) * CGFloat($0) * 0.6) }
            canvas.select(Tool.highlight)
            drag("荧光笔 1000 点", 1000) { (800 + CGFloat($0 * 6 % 6000), 900 + CGFloat($0 % 50)) }
            canvas.select(Tool.mosaic)
            let blocks = await longestStall { _ = await eventually { editor.isPixelationReady } }
            print("耗时 等马赛克小图期间主线程最长停顿 \(blocks / .milliseconds(1)) ms")
            drag("框选马赛克", 120) { (300 + CGFloat($0) * 50, 300 + CGFloat($0) * 30) }
            canvas.styles[.mosaic].isBrush = true
            drag("涂抹马赛克 1000 点", 1000) { (500 + CGFloat($0 * 6 % 6500), 3000 + sin(CGFloat($0) / 20) * 500) }
            #expect(await eventually { editor.isPixelationReady })
            canvas.select(Tool.select)
            editor.click(420, 1000)
            drag("移动对象", 120) { (400 + CGFloat($0) * 10, 1000 + CGFloat($0) * 8) }
            editor.zoom(to: 1)
            _ = frame {}
            report("实际大小下滚动 40 点", (0..<60).map { index in frame { editor.scroll.contentView.scroll(to: CGPoint(x: 1000, y: CGFloat(index) * 80)); editor.scroll.reflectScrolledClipView(editor.scroll.contentView) } })
            report("连续缩放", (1..<40).map { index in frame { editor.zoom(to: 0.3 + CGFloat(index) * 0.05) } })

            // 屏幕上的绘制由系统异步光栅化，上面量到的是主线程的时间。这里同步画一整屏，给出光栅化本身的上限。
            let screen = CGContext(data: nil, width: 3200, height: 1800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            screen.translateBy(x: 0, y: 1800); screen.scaleBy(x: 3200 / 7680, y: -1800 / 4320)
            let small = try canvas.backdrop.level(for: 3200 / 7680)
            report("同步画一整屏 3200×1800", (0..<10).map { _ in clock.measure {
                Painter(size: canvas.backdrop.size, image: small, interpolation: .medium, pixelated: canvas.pixelated).draw(canvas.document, in: screen)
            } })

            let base = canvas.backdrop.base, owner = studio.bench.ledger.host
            report("生成一张马赛克小图（后台）", try (0..<5).map { index in
                let wanted = Pixelation(block: 16 + index, visible: canvas.full, hidden: [])
                return try clock.measure { try wanted.render(base, owner: owner).release() }
            })
            var made: ImageRef!
            report("合成（后台）", try (0..<5).map { _ in try clock.measure { made?.release(); made = try Composer.make(canvas.document, base: base, owner: owner) } })
            report("编码 PNG（后台）", try (0..<3).map { _ in try clock.measure { _ = try made.pngData() } })
            made.release()
            let copied = clock.now
            let copying = await longestStall { editor.copyImage(); _ = await eventually { canvas.busy == nil } }
            print("耗时 复制：\((clock.now - copied) / .milliseconds(1)) ms（剪贴板为替身，不含编码），其间主线程最长停顿 \(copying / .milliseconds(1)) ms")
            print("耗时 内存：画满之后 \(megabytes) MB")
            try await studio.close()
        }
    }
}
