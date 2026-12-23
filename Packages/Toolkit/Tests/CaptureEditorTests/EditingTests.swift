import AppKit
@testable import CaptureEditor
import Contracts
import Testing
import ToolkitTestSupport

extension 画布窗口 {
    /// 真实窗口里的绘制与编辑，按鼠标和按键驱动。
    @MainActor @Suite struct 编辑 {
        let studio = Studio()
        func pixel(_ editor: EditorController, _ x: Int, _ y: Int) throws -> [UInt8] { TestImage.pixel(try editor.exported(studio.bench.ledger.host), x, y) }
        /// 画布此刻在屏幕上的样子，一个图像像素对一个像素。
        func seen(_ editor: EditorController) -> CGImage {
            let bounds = editor.view.bounds, width = Int(bounds.width), height = Int(bounds.height)
            let backing = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            backing.translateBy(x: -bounds.minX, y: CGFloat(height) + bounds.minY); backing.scaleBy(x: 1, y: -1)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: backing, flipped: true)
            editor.view.draw(bounds)
            NSGraphicsContext.current = nil
            return backing.makeImage()!
        }
        func hover(_ editor: EditorController, _ x: CGFloat, _ y: CGFloat) {
            editor.view.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: editor.view.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: 0,
                                                            windowNumber: editor.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        }

        // MARK: 逐工具
        @Test(arguments: [Tool.pen, .highlight, .mosaic, .redact, .line, .arrow, .rectangle, .ellipse, .number])
        func 每个工具都能画出_移动_撤销和重做(_ tool: Tool) async throws {
            let editor = try await studio.open(picture(400, 300) { $0.setFillColor(CGColor(gray: 0.2, alpha: 1)); for x in stride(from: 0, to: 400, by: 6) { $0.fill(CGRect(x: x, y: 0, width: 3, height: 300)) } }, tool: tool)
            let blank = bytes(try editor.exported(studio.bench.ledger.host))
            editor.drag((100, 100), (140, 110), (200, 180))
            #expect(editor.marks.count == 1 && editor.marks[0].tool == tool && editor.canvas.tool == tool && editor.canvas.selection == editor.marks[0].id)   // 画完仍是这个工具，并选中刚画的
            let drawn = editor.marks[0], after = bytes(try editor.exported(studio.bench.ledger.host))
            #expect(after != blank)

            editor.press("V")
            let grab: (CGFloat, CGFloat) = switch tool { case .rectangle: (100, 140); case .ellipse: (100, 140); case .pen, .highlight: (140, 110); case .number: (200, 180); default: (150, 140) }
            editor.drag(grab, (grab.0 + 10, grab.1 + 5), (grab.0 + 30, grab.1 + 20))
            let moved = try #require(editor.marks.first)
            #expect(moved.id == drawn.id && abs(moved.frame.minX - drawn.frame.minX - 30) < 0.01 && abs(moved.frame.minY - drawn.frame.minY - 20) < 0.01)
            #expect(editor.canvas.selection == drawn.id)

            editor.undo(); #expect(editor.marks == [drawn])
            editor.undo(); #expect(editor.marks.isEmpty && !editor.canvas.canUndo)
            #expect(bytes(try editor.exported(studio.bench.ledger.host)) == blank)
            editor.redo(); #expect(bytes(try editor.exported(studio.bench.ledger.host)) == after)
            editor.redo(); #expect(editor.marks == [moved] && !editor.canvas.canRedo)
            try await studio.close()
        }
        @Test func 新操作清空重做() async throws {
            let editor = try await studio.open(picture(300, 200), tool: .rectangle)
            editor.drag((20, 20), (80, 80)); editor.drag((100, 20), (180, 80))
            editor.undo(); #expect(editor.canvas.canRedo)
            editor.drag((20, 100), (80, 160))
            #expect(!editor.canvas.canRedo && editor.marks.count == 2)
            try await studio.close()
        }
        @Test func 编号自动递增_撤销后接着用同一个号_编辑不影响别的编号() async throws {
            let editor = try await studio.open(picture(400, 200), tool: .number)
            for x in [50, 150, 250] { editor.click(CGFloat(x), 60) }
            #expect(editor.marks.map(\.title) == ["编号 1", "编号 2", "编号 3"])
            editor.undo(); editor.click(250, 120)
            #expect(editor.marks.map(\.title) == ["编号 1", "编号 2", "编号 3"])
            editor.press("V"); editor.click(150, 60); editor.press(.delete)
            editor.press("N"); editor.click(350, 60)
            #expect(editor.marks.map(\.title) == ["编号 1", "编号 3", "编号 4"])
            try await studio.close()
        }
        @Test func 只点一下不留下看不见的空对象_点在已有对象上改为选中() async throws {
            let editor = try await studio.open(picture(300, 200), tool: .redact)
            editor.click(50, 50); #expect(editor.marks.isEmpty && !editor.canvas.isDirty)
            editor.drag((20, 20), (80, 80)); editor.click(50, 50)
            #expect(editor.canvas.tool == .select && editor.canvas.selected?.title == "遮挡")
            try await studio.close()
        }

        /// 沿一行字正好横着拖，高为 0：要么盖住看得见的一条，要么什么也不留，不能留下画不出来的对象。
        @Test(arguments: [Tool.redact, .mosaic]) func 正好横着_竖着拖也至少盖住一个像素(_ tool: Tool) async throws {
            let checkers = picture(300, 200) { $0.setFillColor(CGColor(gray: 0, alpha: 1)); for y in 0..<200 { for x in stride(from: y % 2, to: 300, by: 2) { $0.fill(CGRect(x: x, y: y, width: 1, height: 1)) } } }
            let editor = try await studio.open(checkers, tool: tool)
            var last = bytes(try editor.exported(studio.bench.ledger.host))
            for (from, to) in [((50, 60), (200, 60)), ((60, 20), (60, 150))] as [((CGFloat, CGFloat), (CGFloat, CGFloat))] {
                let count = editor.marks.count
                editor.drag(from, to, release: false)
                #expect(editor.canvas.draft?.frame.isEmpty == false)                             // 拖动时看到的与松手后一致
                editor.mouse(.leftMouseUp, to.0, to.1)
                #expect(editor.marks.count == count + 1 && editor.marks.last.map { min($0.frame.width, $0.frame.height) } == 1)
                let now = bytes(try editor.exported(studio.bench.ledger.host))
                #expect(now != last)
                last = now
            }
            try await studio.close()
        }
        @Test func 遮挡缩到零也留着一个像素_拖回起点就是作罢() async throws {
            let editor = try await studio.open(picture(300, 200), tool: .redact)
            editor.drag((20, 20), (80, 80)); editor.press("V"); editor.click(50, 50)
            editor.drag((50, 80), (50, 40), (50, 20))
            #expect(editor.marks[0].frame == CGRect(x: 20, y: 20, width: 60, height: 1))
            editor.undo(); editor.drag((50, 80), (50, 150), (50, 200)); editor.drag((50, 20), (50, 100), (50, 200))
            #expect(editor.marks[0].frame == CGRect(x: 20, y: 199, width: 60, height: 1))       // 贴着图像下边时不会落到图外
            for _ in 0..<3 { editor.undo() }; #expect(editor.marks.isEmpty)
            for tool in [Tool.redact, .mosaic, .arrow, .line, .rectangle, .ellipse] {
                editor.canvas.select(tool); editor.drag((100, 100), (160, 140), (100, 100))
                #expect(editor.marks.isEmpty && !editor.canvas.isDirty && editor.canvas.draft == nil, "\(tool)")
            }
            try await studio.close()
        }

        // MARK: 落点
        @Test(arguments: [1, 2] as [CGFloat], [0.4, 1, 3] as [CGFloat]) func 任何缩放和像素密度下都落在指针处_粗细不随缩放变(_ scale: CGFloat, _ zoom: CGFloat) async throws {
            let editor = try await studio.open(picture(1000, 800), scale: scale, tool: .redact)
            editor.zoom(to: zoom)
            editor.view.scrollToVisible(CGRect(x: 300, y: 300, width: 40, height: 40))
            editor.drag((300, 300), (320, 320), (340, 330))
            let frame = try #require(editor.marks.first).frame
            // 滚到贴边：窗口四周留白的那一圈里露出的图像同样能画。
            #expect(abs(frame.minX - 300) < 0.6 && abs(frame.minY - 300) < 0.6 && abs(frame.maxX - 340) < 0.6 && abs(frame.maxY - 330) < 0.6)
            #expect(try pixel(editor, 320, 315) == [0, 0, 0, 255] && pixel(editor, 320, 335) == [255, 255, 255, 255] && pixel(editor, 295, 315) == [255, 255, 255, 255])
            editor.canvas.select(Tool.pen)
            #expect(editor.canvas.make([.zero, .zero])?.size == 4 * scale)
            try await studio.close()
        }
        /// 滚动长图按宽度看，不能因为长就把笔和字放大：否则拖到最细也会盖掉整行正文。
        @Test(arguments: [(1600, 6000), (1600, 30000), (30000, 1600)]) func 长图上的粗细与字号和普通截图一样(_ size: (Int, Int)) async throws {
            let editor = try await studio.open(picture(size.0, size.1), scale: 2, tool: .text), canvas = editor.canvas
            #expect(canvas.unit == 2)
            #expect(canvas.newText(at: .zero).size == 48)
            canvas.select(Tool.pen); canvas.style.size = Style.sizes(.pen)!.range.lowerBound
            #expect(canvas.make([.zero, .zero])?.size == 2)
            canvas.select(Tool.mosaic); canvas.style.block = Style.blocks.lowerBound
            #expect(canvas.make([.zero, CGPoint(x: 50, y: 50)])?.block == 8)
            try await studio.close()
        }
        /// 整张缩着看的大图仍按比例加粗，不然线细得看不见。
        @Test func 普通比例的大图仍按大小加粗() async throws {
            let editor = try await studio.open(picture(5120, 2880), scale: 1)
            #expect(abs(editor.canvas.unit - 2.56) < 0.001)
            try await studio.close()
        }
        @Test func 裁剪后落点仍按原图坐标_预览与导出一致() async throws {
            let editor = try await studio.open(picture(400, 300), tool: .crop)
            editor.drag((100, 60), (300, 260)); editor.press(.enter)
            #expect(editor.canvas.document.crop == CGRect(x: 100, y: 60, width: 200, height: 200) && editor.canvas.tool == .select)
            editor.canvas.select(Tool.redact); editor.drag((120, 80), (160, 100))
            #expect(editor.marks[0].frame == CGRect(x: 120, y: 80, width: 40, height: 20))
            let out = try editor.exported(studio.bench.ledger.host)
            #expect(out.width == 200 && out.height == 200 && TestImage.pixel(out, 21, 21) == [0, 0, 0, 255] && TestImage.pixel(out, 61, 21) == [255, 255, 255, 255])
            try await studio.close()
        }
        @Test func 画布上看到的与导出的一致() async throws {
            let editor = try await studio.open(TestImage.make(width: 400, height: 240), tool: .mosaic)
            editor.drag((150, 60), (260, 120))
            editor.canvas.select(Tool.highlight); editor.drag((20, 160), (380, 160))
            editor.canvas.select(Tool.ellipse); editor.drag((40, 40), (120, 130))
            editor.canvas.select(Tool.text); editor.click(280, 40); editor.typeText("看这里"); editor.press(.escape)
            editor.canvas.select(Tool.redact); editor.drag((60, 180), (200, 220))
            #expect(await eventually { editor.isPixelationReady })
            editor.canvas.select(nil as Mark.ID?)
            let seen = bytes(seen(editor)), made = bytes(try editor.exported(studio.bench.ledger.host))
            let different = stride(from: 0, to: seen.count, by: 4).count { index in (0..<3).contains { abs(Int(seen[index + $0]) - Int(made[index + $0])) > 3 } }
            #expect(different == 0)
            try await studio.close()
        }

        /// 头部比杆宽得多，看得见的地方都要点得到。
        @Test(arguments: [0, 1, 2]) func 点在箭头头部两翼也能选中(_ tier: Int) async throws {
            let editor = try await studio.open(picture(500, 300), tool: .arrow), canvas = editor.canvas
            canvas.tier = tier
            editor.drag((50, 150), (400, 150)); editor.press("V")
            let size = editor.marks[0].size
            for side in [-3, 3] as [CGFloat] {
                let x = 400 - 7 * size, y = 150 + side * size
                #expect(try pixel(editor, Int(x), Int(y)) == [0xE5, 0x35, 0x2B, 255])
                editor.click(x, y); #expect(canvas.selection == editor.marks[0].id)
                editor.press(.escape)
                editor.click(x - size - 8, 150 + side * (size + 1)); #expect(canvas.selection == nil)   // 头部后面、杆旁边的空白不算
            }
            try await studio.close()
        }

        // MARK: 调整
        @Test func 选中后拖把手缩放_方向键微调_改颜色粗细_删除_都能撤销() async throws {
            let editor = try await studio.open(picture(400, 300), tool: .rectangle)
            editor.drag((100, 100), (200, 180)); editor.press("V"); editor.click(100, 140)
            editor.drag((200, 180), (250, 220), (300, 240))
            #expect(editor.marks[0].frame == CGRect(x: 100, y: 100, width: 200, height: 140))
            editor.press(.right); editor.press(.down, .shift)
            #expect(editor.marks[0].frame.origin == CGPoint(x: 101, y: 110))
            editor.canvas.style.ink = .blue
            #expect(editor.marks[0].ink == .blue)
            #expect(editor.canvas.styles[.rectangle].ink == .red)                            // 只改选中的，不动工具默认
            editor.canvas.beginGroup()                                                       // 滑块从按下到松开
            for size in 4...12 { editor.canvas.style.size = CGFloat(size) }
            editor.canvas.endGroup()
            #expect(editor.marks[0].size == 12)
            editor.undo(); #expect(editor.marks[0].size == 4 && editor.marks[0].ink == .blue)    // 整段滑动算一步
            editor.press(.delete); #expect(editor.marks.isEmpty && editor.canvas.selection == nil)
            editor.undo(); #expect(editor.marks.count == 1)
            for _ in 0..<5 { editor.undo() }
            #expect(editor.marks.isEmpty)
            try await studio.close()
        }
        @Test func 马赛克画完可直接调格子_涂抹沿笔迹() async throws {
            let editor = try await studio.open(picture(400, 200) { $0.setFillColor(CGColor(gray: 0, alpha: 1)); for x in stride(from: 0, to: 400, by: 10) { $0.fill(CGRect(x: x, y: 0, width: 5, height: 200)) } }, tool: .mosaic)
            editor.drag((20, 20), (120, 80))
            editor.canvas.style.block = 25
            #expect(editor.marks[0].block == 25 && editor.canvas.tool == .mosaic)
            editor.drag((27, 27), (60, 60))                                                  // 就从刚画完那块的角上接着画：离把手过了 9 点，不会误拖它
            #expect(editor.marks.count == 2 && editor.marks[0].frame == CGRect(x: 20, y: 20, width: 100, height: 60))
            #expect(editor.canvas.selection == editor.marks[1].id)
            editor.canvas.styles[.mosaic].isBrush = true
            editor.drag((200, 100), (300, 100), (380, 100))
            #expect(editor.marks[2].tool == .mosaic && editor.marks[2].size == 32)
            let out = try editor.exported(studio.bench.ledger.host), original = editor.canvas.backdrop
            #expect(TestImage.pixel(out, 290, 100)[0] > 60 && TestImage.pixel(out, 290, 100)[0] < 200)
            #expect(TestImage.pixel(out, 292, 130) == TestImage.pixel(try original.base.cgImage(), 292, 130))
            try await studio.close()
        }
        @Test(arguments: [0.5, 1] as [CGFloat]) func 把手9点以内是调整刚画的_以外照常画新的(_ zoom: CGFloat) async throws {
            let editor = try await studio.open(picture(600, 400), tool: .rectangle)
            editor.zoom(to: zoom)
            let near = 6 / zoom, far = 7 / zoom                                                // 斜着离开：8.5 点与 9.9 点
            editor.drag((100, 100), (300, 200))
            editor.drag((300 + near, 200 + near), (320, 220), (340, 240))
            #expect(editor.marks.map(\.frame) == [CGRect(x: 100, y: 100, width: 240, height: 140)] && editor.canvas.tool == .rectangle && editor.canvas.selection == editor.marks[0].id)
            editor.drag((340 - far, 240 - far), (360, 300), (400, 330))
            #expect(editor.marks.count == 2 && editor.marks[0].frame.maxX == 340 && editor.canvas.selection == editor.marks[1].id)
            let first = editor.marks[1].frame
            editor.drag((first.midX, first.minY), (500, 100), (520, 60))                       // 四边正中没有把手
            #expect(editor.marks.count == 3 && editor.marks[1].frame == first)

            editor.canvas.select(Tool.arrow)
            editor.drag((50, 300), (200, 350)); editor.drag((200 + near, 350 + near), (250, 380))
            #expect(editor.marks.count == 4 && editor.marks[3].shape == .arrow(CGPoint(x: 50, y: 300), CGPoint(x: 250, y: 380)))
            editor.undo(); #expect(editor.marks[3].shape == .arrow(CGPoint(x: 50, y: 300), CGPoint(x: 200, y: 350)))
            // 写字时下一笔常从上一笔的头上起笔，编号常挨着放：这两样画完不露把手。
            editor.canvas.select(Tool.pen)
            editor.drag((400, 300), (450, 300), (500, 300)); editor.drag((400, 300), (400, 330), (400, 360))
            #expect(editor.marks.count == 6)
            editor.canvas.select(Tool.number); editor.click(550, 50); editor.click(550, 60)
            #expect(editor.marks.count == 8 && editor.canvas.selected?.title == "编号 2")
            try await studio.close()
        }
        @Test func 改颜色和粗细作用于刚画的对象_也用于接下来画的_先按Esc就只管接下来的() async throws {
            let editor = try await studio.open(picture(400, 300), tool: .arrow), canvas = editor.canvas
            editor.drag((50, 50), (150, 100))
            canvas.style.ink = .green; canvas.tier = 2
            #expect(editor.marks[0].ink == .green && editor.marks[0].size == 7 && canvas.tier == 2)
            editor.drag((50, 150), (150, 200))
            #expect(editor.marks[1].ink == .green && editor.marks[1].size == 7)
            editor.press(.escape); #expect(canvas.selection == nil && canvas.tool == .arrow && !editor.isClosed)
            canvas.style.ink = .blue; canvas.tier = 0
            #expect(editor.marks.allSatisfy { $0.ink == .green && $0.size == 7 })
            editor.drag((50, 220), (150, 280)); #expect(editor.marks[2].ink == .blue && editor.marks[2].size == 2)
            // 文字打完也一样。
            canvas.select(Tool.text); editor.click(250, 50); editor.typeText("看这里"); editor.press(.escape)
            canvas.style.ink = .purple; #expect(editor.marks[3].ink == .purple && canvas.selection == editor.marks[3].id)
            try await studio.close()
        }
        @Test func 三档的数值与默认中档_拉过把手后不在档上() async throws {
            let expected: [Tool: [CGFloat]] = [.pen: [2, 4, 7], .line: [2, 4, 7], .arrow: [2, 4, 7], .rectangle: [2, 4, 7], .ellipse: [2, 4, 7], .highlight: [10, 16, 28],
                                               .text: [16, 24, 36], .number: [22, 30, 44], .mosaic: [16, 32, 56]]
            for tool in Tool.allCases {
                #expect(Style.tiers(tool).map(\.size) == expected[tool] ?? [])
                if let sizes = expected[tool] { #expect(Style.initial(tool).size == sizes[1]) }
            }
            #expect(Style.tiers(.pen).map(\.title) == ["细", "中", "粗"] && Style.tiers(.text).map(\.title) == ["小字", "中字", "大字"] && Style.tiers(.mosaic).map(\.title) == ["小", "中", "大"])

            let editor = try await studio.open(picture(5120, 2880), tool: .number), canvas = editor.canvas        // 大图的单位不是整数，换算后仍认得出是哪一档
            #expect(canvas.tier == 1)
            editor.click(1000, 1000); #expect(canvas.tier == 1)
            canvas.tier = 2; #expect(canvas.tier == 2 && canvas.style.size == 44)
            let steps = editor.marks[0]; canvas.tier = 2; editor.undo()
            #expect(editor.marks[0].size < steps.size)                                          // 再点同一档不算一步
            editor.press("V"); editor.click(1000, 1000)
            let edge = editor.marks[0].frame.maxX
            editor.drag((edge, editor.marks[0].frame.maxY), (edge + 50, 1050), (edge + 100, 1100))
            #expect(canvas.tier == nil && editor.marks[0].size > steps.size)
            // 文字用自己的工具也能拉；拉出来的大小不带给下一个。
            canvas.select(Tool.text); editor.click(2000, 1000); editor.typeText("字"); editor.press(.escape)
            let text = editor.marks[1].frame
            editor.drag((text.maxX, text.maxY), (text.maxX + 200, text.maxY + 200), (text.maxX + 300, text.maxY + 300))
            #expect(canvas.tier == nil && canvas.tool == .text)
            canvas.style.ink = .blue; #expect(canvas.styles[.text].ink == .blue && canvas.styles[.text].size == 24)

            canvas.select(Tool.redact); #expect(canvas.tiers.isEmpty && canvas.tier == nil)
            canvas.select(Tool.mosaic); #expect(canvas.tiers.isEmpty)
            editor.drag((3000, 1000), (3500, 1500))
            canvas.style.isBrush = true; #expect(canvas.tiers.count == 3)
            let marks = editor.marks
            canvas.tier = 0; #expect(canvas.tier == 0 && editor.marks == marks)                  // 刚画的是框选，笔刷只管接下来的
            try await studio.close()
        }

        // MARK: 改用遮挡
        @Test(arguments: [false, true]) func 改用遮挡原地换掉马赛克_盖住全部像素_一次撤销还原(_ isBrush: Bool) async throws {
            let stripes = picture(400, 240) { $0.setFillColor(CGColor(gray: 0.2, alpha: 1)); for x in stride(from: 0, to: 400, by: 6) { $0.fill(CGRect(x: x, y: 0, width: 3, height: 240)) } }
            let editor = try await studio.open(stripes, tool: .mosaic), canvas = editor.canvas, host = studio.bench.ledger.host
            let plain = try editor.exported(host)
            canvas.styles[.mosaic].isBrush = isBrush
            editor.drag((101, 80), (180, 120), (260, 90))
            let before = editor.marks, blurred = try editor.exported(host)
            canvas.switchToRedaction()
            #expect(canvas.tool == .redact && editor.marks.count == 1 && editor.marks[0].tool == .redact && canvas.selection == before[0].id)
            #expect(isBrush || editor.marks[0].frame == before[0].frame)
            let covered = try editor.exported(host), a = bytes(plain), b = bytes(blurred), c = bytes(covered)
            for at in stride(from: 0, to: a.count, by: 4) where a[at..<at + 4] != b[at..<at + 4] { if Array(c[at..<at + 4]) != [0, 0, 0, 255] { Issue.record("露出 \(at / 4 % 400),\(at / 4 / 400)"); break } }
            editor.undo(); #expect(editor.marks == before)
            editor.redo(); #expect(editor.marks[0].tool == .redact)
            try await studio.close()
        }
        @Test func 没选中马赛克时改用遮挡只换工具() async throws {
            let editor = try await studio.open(picture(300, 200), tool: .mosaic)
            editor.drag((20, 20), (80, 80)); editor.press(.escape)
            let marks = editor.marks
            editor.canvas.switchToRedaction()
            #expect(editor.canvas.tool == .redact && editor.marks == marks && editor.canvas.selection == nil)
            editor.undo(); #expect(editor.marks.isEmpty)
            try await studio.close()
        }

        // MARK: 编号预影
        @Test func 编号预影只在屏幕上_不进文档与导出_不算未保存() async throws {
            let editor = try await studio.open(picture(400, 300), tool: .number), blank = bytes(try editor.exported(studio.bench.ledger.host))
            hover(editor, 200, 150)
            let ghost = try #require(editor.view.ghost), at = ghost.frame
            #expect(ghost.title == "编号 1" && ghost.size == 30 && (15...20).contains(hypot(at.midX - 200, at.midY - 150)))   // 挨着指针，不盖住它
            #expect(editor.marks.isEmpty && !editor.canvas.isDirty && !editor.canvas.canUndo)
            #expect(bytes(try editor.exported(studio.bench.ledger.host)) == blank)
            // 55% 的红盖在白底上。
            let tint = TestImage.pixel(seen(editor), Int(at.minX) + 4, Int(at.midY))
            for (seen, ink) in zip(tint, [0xE5, 0x35, 0x2B]) { #expect(abs(Double(seen) - (255 * 0.45 + Double(ink) * 0.55)) < 3) }

            editor.click(200, 150); #expect(editor.view.ghost == nil && editor.marks[0].frame.midX == 200)   // 落点是指针处
            hover(editor, 300, 200); #expect(editor.view.ghost?.title == "编号 2")
            editor.undo(); #expect(editor.view.ghost?.title == "编号 1")
            editor.canvas.style.ink = .blue; #expect(editor.view.ghost?.ink == .blue)
            editor.press("P"); #expect(editor.view.ghost == nil)
            editor.press("N"); #expect(editor.view.ghost != nil)
            editor.view.mouseExited(with: NSEvent()); #expect(editor.view.ghost == nil)
            #expect(!editor.canvas.isDirty)
            try await studio.close()
        }

        @Test func 拖动途中按Esc作废这一笔_松手也不留下_途中的撤销与删除不生效() async throws {
            let editor = try await studio.open(picture(300, 200), tool: .pen)
            editor.drag((20, 20), (60, 60), release: false); editor.press(.escape); editor.mouse(.leftMouseDragged, 90, 90); editor.mouse(.leftMouseUp, 90, 90)
            #expect(editor.marks.isEmpty && !editor.canvas.canUndo && !editor.isClosed)
            editor.canvas.select(Tool.redact); editor.drag((20, 20), (80, 80)); editor.press("V")
            let before = editor.marks
            editor.drag((50, 50), (90, 90), release: false); editor.press(.delete); editor.undo()
            #expect(editor.marks == before)
            editor.press(.escape); editor.mouse(.leftMouseUp, 90, 90)
            #expect(editor.marks == before)
            try await studio.close()
        }

        // MARK: 裁剪
        @Test func 裁剪可撤销_可重裁_可还原_取消不留痕迹() async throws {
            let editor = try await studio.open(picture(400, 300), tool: .crop)
            editor.drag((50, 50), (250, 250)); editor.press(.escape)
            #expect(editor.canvas.document.crop == nil && !editor.canvas.isDirty && !editor.canvas.canUndo && !editor.isClosed)
            editor.press("C"); editor.drag((50, 50), (250, 250)); editor.press(.enter)
            #expect(editor.canvas.document.crop == CGRect(x: 50, y: 50, width: 200, height: 200) && editor.view.frame.size == CGSize(width: 200, height: 200))
            editor.press("C")
            #expect(editor.view.frame.size == CGSize(width: 400, height: 300))                  // 重新裁剪时能看到整张图，可往外放
            editor.drag((250, 250), (300, 280)); editor.press(.left); editor.press(.up, .option); editor.press(.enter)
            #expect(editor.canvas.document.crop == CGRect(x: 49, y: 50, width: 250, height: 229))
            editor.undo(); #expect(editor.canvas.document.crop == CGRect(x: 50, y: 50, width: 200, height: 200))
            editor.undo(); #expect(editor.canvas.document.crop == nil && editor.view.frame.size == CGSize(width: 400, height: 300))
            editor.redo(); #expect(editor.canvas.document.crop?.width == 200)
            editor.press("C"); editor.canvas.previewCrop(editor.canvas.full); editor.press(.enter)
            #expect(editor.canvas.document.crop == nil)
            try await studio.close()
        }

        @Test func 正在裁剪的状态_开始到确认或取消为止() async throws {
            let editor = try await studio.open(picture(400, 300), tool: .crop), canvas = editor.canvas
            #expect(canvas.isCropping)
            editor.press(.escape); #expect(!canvas.isCropping && canvas.tool == .select)
            editor.press("C"); #expect(canvas.isCropping)
            editor.drag((50, 50), (250, 250)); editor.press(.enter); #expect(!canvas.isCropping)
            editor.press("C"); editor.drag((250, 250), (200, 200)); editor.press("P")              // 换工具照旧应用
            #expect(!canvas.isCropping && canvas.document.crop == CGRect(x: 50, y: 50, width: 150, height: 150))
            try await studio.close()
        }
        @Test func 裁剪框与角标画在范围外侧_贴边才往里收() async throws {
            let editor = try await studio.open(picture(400, 300), tool: .crop), yellow: [UInt8] = [0xFF, 0xB5, 0x1F, 255]
            func corner(_ image: CGImage, _ x: Int, _ y: Int) -> Bool { zip(TestImage.pixel(image, x, y), yellow).allSatisfy { abs(Int($0) - Int($1)) < 3 } }
            let whole = seen(editor)                                                               // 一开始是整张图，四角都贴边
            #expect(corner(whole, 2, 12) && corner(whole, 397, 288) && corner(whole, 12, 2) && !corner(whole, 2, 60))
            editor.drag((100, 60), (300, 210))
            let some = seen(editor)
            for y in [100, 125, 150] { #expect(TestImage.pixel(some, 100, y) == [255, 255, 255, 255] && TestImage.pixel(some, 299, y) == [255, 255, 255, 255]) }
            for y in 62..<80 { #expect(corner(some, 97, y) && TestImage.pixel(some, 100, y) == [255, 255, 255, 255]) }
            #expect(!corner(some, 97, 90) && corner(some, 99, 90))                                 // 臂长 26，之后只剩 1.5 点的框
            #expect(TestImage.pixel(some, 50, 50)[0] < 140 && TestImage.pixel(some, 167, 100)[0] < 230)   // 外面压暗，里面有三分线
            try await studio.close()
        }

        /// 角标的臂与四边都看得见，按上去只动那条边，不能丢掉已框好的范围重新框。
        @Test(arguments: [0.5, 1] as [CGFloat]) func 从角标臂上或边上任意处拖_只动那条边(_ zoom: CGFloat) async throws {
            let editor = try await studio.open(picture(600, 400), tool: .crop), canvas = editor.canvas
            editor.zoom(to: zoom)
            editor.drag((100, 100), (300, 250), (400, 300))
            let near = 5 / zoom, far = 8 / zoom
            editor.drag((100 + 18 / zoom, 100 - 2 / zoom), (118, 70), (118, 60)); #expect(canvas.cropping == CGRect(x: 100, y: 60, width: 300, height: 240))
            editor.drag((330, 300 + near), (330, 320), (330, 340)); #expect(canvas.cropping == CGRect(x: 100, y: 60, width: 300, height: 280))
            editor.drag((100 + near, 130), (80, 130), (60, 130)); #expect(canvas.cropping == CGRect(x: 60, y: 60, width: 340, height: 280))
            editor.drag((400 - near, 270), (430, 270), (450, 270)); #expect(canvas.cropping == CGRect(x: 60, y: 60, width: 390, height: 280))
            editor.drag((60 + far, 130), (80 + far, 140)); #expect(canvas.cropping == CGRect(x: 80, y: 70, width: 390, height: 280))   // 再往里是移动
            editor.drag((80 - far, 130), (20, 40)); #expect(canvas.cropping == CGRect(x: 20, y: 40, width: 60 - far, height: 90))       // 再往外是重新框
            // 范围很小时中间仍能整体移动。
            canvas.previewCrop(CGRect(x: 200, y: 200, width: 60 / zoom, height: 8 / zoom))
            editor.drag((200 + 30 / zoom, 200 + 4 / zoom), (240 + 30 / zoom, 200 + 4 / zoom)); #expect(canvas.cropping?.origin == CGPoint(x: 240, y: 200) && canvas.cropping?.height == 8 / zoom)
            try await studio.close()
        }

        // MARK: 文字
        @Test func 输入文字_整段算一步_双击再改_清空即删除() async throws {
            let editor = try await studio.open(picture(500, 300), tool: .text)
            editor.click(60, 60)
            #expect(editor.window.firstResponder === editor.view.typingView && editor.view.typingView?.insertionPointColor == .controlAccentColor)
            editor.typeText("第一"); editor.typeText("行"); editor.press(.enter); editor.typeText("第二行")
            #expect(editor.marks.count == 1)
            editor.press(.escape)
            #expect(editor.view.typingView == nil && editor.window.firstResponder === editor.view && !editor.isClosed)
            guard case .text(let block) = editor.marks[0].shape else { Issue.record("不是文字"); return }
            #expect(block.string == "第一行\n第二行" && block.origin == CGPoint(x: 60, y: 60))
            #expect(bytes(try editor.exported(studio.bench.ledger.host)) != bytes(picture(500, 300)))
            editor.undo(); #expect(editor.marks.isEmpty); editor.redo(); #expect(editor.marks.count == 1)

            editor.press("V"); editor.click(70, 70, clicks: 1); editor.click(70, 70, clicks: 2)
            let input = try #require(editor.view.typingView)
            #expect(input.string == "第一行\n第二行")
            input.selectAll(nil); editor.press(.delete)
            #expect(editor.marks.isEmpty)
            editor.click(400, 250)                                                              // 点别处结束，不顺手再建一个
            #expect(editor.view.typingView == nil && editor.marks.isEmpty)
            editor.undo(); #expect(editor.marks.count == 1)
            try await studio.close()
        }
        /// 很短的字整个落在把手的范围里：没拖动就是要改字，拖动才是调整。
        @Test func 刚打完的短字点一下就能接着改_拖动仍是调整() async throws {
            let editor = try await studio.open(picture(300, 200), tool: .text)
            editor.click(60, 60); editor.typeText("1"); editor.press(.escape)
            let frame = editor.marks[0].frame
            #expect(frame.width < 18 && editor.canvas.selection == editor.marks[0].id)
            editor.mouse(.leftMouseDown, frame.midX, frame.midY); editor.mouse(.leftMouseDragged, frame.midX + 1, frame.midY); editor.mouse(.leftMouseUp, frame.midX + 1, frame.midY)   // 手抖一点也算点
            #expect(editor.view.typingView?.string == "1")
            editor.typeText("2"); editor.press(.escape)
            guard case .text(let block) = editor.marks[0].shape else { Issue.record("不是文字"); return }
            #expect(editor.marks.count == 1 && block.string == "12" && editor.marks[0].size == 24)
            let old = editor.marks[0].frame
            editor.drag((old.maxX, old.maxY), (old.maxX + 20, old.maxY + 20), (old.maxX + 40, old.maxY + 40))
            #expect(editor.view.typingView == nil && editor.marks.count == 1 && editor.marks[0].size > 24)
            try await studio.close()
        }
        @Test func 空的文字框不留下对象也不算修改() async throws {
            let editor = try await studio.open(picture(300, 200), tool: .text)
            editor.click(60, 60); editor.typeText("  "); editor.press(.escape)
            #expect(editor.marks.isEmpty && !editor.canvas.canUndo && !editor.canvas.isDirty)
            try await studio.close()
        }
        @Test func 输入中撤销先撤刚打的字_再撤就结束输入() async throws {
            let editor = try await studio.open(picture(300, 200), tool: .text)
            editor.click(60, 60); editor.typeText("错误")
            editor.undo(); #expect(editor.marks.isEmpty && editor.view.typingView?.string == "")
            editor.redo(); #expect(editor.view.typingView?.string == "错误" && editor.marks.count == 1)
            try await studio.close()
        }
        /// 组字中的 Esc、回车、方向键、Delete 都归输入法；没上屏的拼音不进文档。
        @Test func 中文组字时按键不误触发() async throws {
            let editor = try await studio.open(picture(400, 200), tool: .text)
            editor.click(60, 60); editor.typeText("错")
            let input = try #require(editor.view.typingView)
            input.setMarkedText("wu", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(input.hasMarkedText())
            editor.view.textDidChange(Notification(name: NSText.didChangeNotification, object: input))   // 有的输入法组字途中也会通知
            func text() -> String? { if case .text(let block) = editor.marks.first?.shape { block.string } else { nil } }
            #expect(text() == "错")
            editor.canvas.style.size = 40; editor.canvas.style.ink = .blue                     // 组字途中改样式不打断
            #expect(input.hasMarkedText())
            editor.typeText("误")
            #expect(text() == "错误" && !input.hasMarkedText())
            // 上屏后输入框里每个字都是新样式，与文档、导出一致。
            func isStyled(_ size: CGFloat, _ ink: Ink) -> Bool {
                (0..<input.string.utf16.count).allSatisfy {
                    let now = input.textStorage!.attributes(at: $0, effectiveRange: nil)
                    return (now[.font] as? NSFont)?.pointSize == size && (now[.foregroundColor] as? NSColor)?.cgColor == ink.cgColor
                }
            }
            #expect(isStyled(40, .blue) && editor.marks[0].size == 40 && editor.marks[0].ink == .blue)
            editor.canvas.style.size = 30; editor.undo(); editor.redo()                          // 撤销回来的字也不带旧样式
            #expect(input.string == text() && isStyled(30, .blue))
            input.setMarkedText("xin", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            editor.copyImage()                                                                  // 组到一半就复制：按眼前所见留下
            #expect(text() == "错误xin")
            #expect(await eventually { editor.canvas.busy == nil })
            try await studio.close()
        }

        /// 输入法没要这次 Esc 时，系统把它沿响应链一直送到窗口。
        @Test func 输入中Esc先退出输入_组字时只撤拼音_都不弹关闭询问() async throws {
            let editor = try await studio.open(picture(400, 200), tool: .text)
            editor.click(60, 60); editor.typeText("错")
            let input = try #require(editor.view.typingView)
            func compose() { input.setMarkedText("wu", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)) }
            for leave in [{ input.doCommand(by: #selector(NSResponder.cancelOperation(_:))) }, { editor.window.cancelOperation(nil) }] {
                compose(); #expect(input.hasMarkedText())
                leave()
                #expect(!input.hasMarkedText() && input.string == "错" && editor.view.typingView === input)
            }
            input.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
            #expect(editor.view.typingView == nil && editor.marks.count == 1)

            editor.click(200, 100); editor.typeText("第二段")
            editor.window.makeFirstResponder(nil)                                               // 焦点到了工具栏或窗口本身
            #expect(editor.view.typingView != nil)
            editor.window.cancelOperation(nil)
            #expect(editor.view.typingView == nil && editor.marks.count == 2)
            #expect(await !brief { editor.window.attachedSheet != nil })
            try await studio.close()
        }

        // MARK: Esc 与关闭
        @Test func Esc逐层退出_连按不丢修改_按住不放不关闭() async throws {
            let editor = try await studio.open(picture(300, 200), tool: .redact)
            editor.drag((20, 20), (80, 80)); editor.press("V"); editor.click(50, 50)
            editor.press(.escape); #expect(editor.canvas.selection == nil && editor.window.attachedSheet == nil)
            for _ in 0..<20 { editor.press(.escape, isRepeat: true) }
            #expect(await !brief { editor.window.attachedSheet != nil })
            for _ in 0..<3 {
                // 上一轮询问可能还差一拍才收尾，期间的 Esc 本来就会被忽略。
                #expect(await eventually { if editor.window.attachedSheet == nil { for _ in 0..<3 { editor.press(.escape) } }; return editor.window.attachedSheet != nil })
                #expect(!editor.isClosed && editor.window.sheets.count == 1)                       // 连按不会叠出几个，也不会当成放弃
                try editor.answer("取消")
                #expect(await eventually { editor.window.attachedSheet == nil })
            }
            #expect(!editor.isClosed && editor.marks.count == 1 && editor.canvas.isDirty)
            try await studio.close()
        }
        /// 条件在一小段时间里是否出现过。
        func brief(_ condition: () -> Bool) async -> Bool {
            for _ in 0..<60 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(1)) }
            return false
        }
    }
}
