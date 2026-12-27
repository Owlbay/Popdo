import AppKit
@testable import CaptureScroll
import Contracts
import CoreVideo
import Foundation
import LiveCapture
import Look
import PluginRuntime
import Testing
import ToolkitTestSupport
import WorkBudget

@MainActor @Suite struct 长截图全程 {
    private let page = Rig.page

    @Test func 清单与登记() throws {
        let rig = try Rig(), manifest = ScrollComponent.manifest, start = manifest.actions[0]
        #expect(!manifest.enabledByDefault && manifest.background == nil && manifest.title == "长截图" && rig.bench.router.catalog.conflicts.isEmpty)
        #expect(start.title == "长截图" && start.usesTarget && start.onRepeat == .reveal && start.controls == [.reveal, .finish] && start.permissions == [.screenCapture])
        #expect(start.entries == [.menu, .search, .hotkey, .selectionToolbar] && start.effects == [.capturesScreen, .startsLiveCapture])
        #expect(rig.component == nil)   // 没用过就没有实例
    }
    @Test func 准备条要什么_只框区域_从选区转来说明不含标注() async throws {
        let rig = try Rig()
        for (entry, note) in [(EntryID.menu, nil), (.selectionToolbar, "不含刚才的标注和遮挡")] {
            let task = try await rig.prepare(from: entry), plan = rig.live.plans.last!
            #expect(plan.title == "长截图" && plan.startTitle == "开始长截图" && plan.modes == [.region] && plan.audio.isEmpty && !plan.countsDown && plan.items.isEmpty && plan.note == note)
            #expect(plan.frame.fps == 12 && plan.frame.pixelFormat == .bgra && !plan.frame.showsCursor && plan.frame.maxLongEdge == nil && plan.target == Rig.region)
            rig.live.cancel()
            #expect(await task.value.error == .cancelled)
        }
        #expect(rig.leftovers.isEmpty && rig.bench.ledger.entries().isEmpty)
    }
    @Test func 整块屏换成同样大的区域_窗口请用户重新框() async throws {
        let rig = try Rig(), display = ScreenTarget.Display(id: 9999, uuid: "TEST", pixelWidth: 800, pixelHeight: 600, scale: 2)
        for (target, expected) in [(ScreenTarget.display(display), ScreenTarget.region(CGRect(x: 0, y: 0, width: 800, height: 600), on: display)), (.window(.init(number: 1, processID: 1)), nil)] as [(ScreenTarget, ScreenTarget?)] {
            let task = try await rig.prepare(target: target)
            #expect(rig.live.plans.last!.target == expected)
            rig.live.cancel(); _ = await task.value
        }
    }

    /// A10：从头滚到底，成图与原页面逐像素相等。
    @Test func 一路停稳往下滚_完成后与原页面逐像素相等() async throws {
        let rig = try Rig(), task = try await rig.begin()
        #expect(rig.hint == .begin && rig.session.frameStyle == .corners && rig.session.attached?.anchor == .trailing)
        #expect(rig.side.texts == ["360 × 600"] && rig.side.names == ["撤回末段", "取消", "完成"] && !rig.side.buttons[0].isEnabled)
        #expect(rig.component!.unsaved.map(\.title) == ["长截图"] && rig.component!.unsaved[0].detail == "拼接中，已拼 600 像素高")
        for row in Array(stride(from: 350, to: page.end, by: 350)) + [page.end] { await rig.grow(to: row) }
        let height = page.whole(to: page.end).count
        #expect(rig.side.texts == ["360 × \(height)"] && rig.side.buttons[0].isEnabled)
        #expect(await soon { rig.bench.router.sessions[0].status == SessionStatus("360 × \(height)") })
        let hints = rig.hints
        rig.side.press("完成")
        #expect(await task.value.isSuccess && rig.live.occupancy == nil)
        let result = rig.results[0]
        #expect(result.picture.height == height && result.isUnsaved && (result.window as? Unshown)?.shows == 1 && rig.asked.isEmpty && hints.isClosed)
        #expect(try rig.pixels(result.picture) == page.whole(to: page.end))
        #expect(rig.component!.unsaved.map(\.detail) == ["\(height) 像素高，未保存"])
        await rig.close()
    }
    @Test func 滚动途中的帧不拼() async throws {
        let rig = try Rig(), task = try await rig.begin()
        for (step, row) in [120, 260, 300].enumerated() { rig.session.send(page.frame(at: row).buffer, at: 0.03 * Double(step + 1)) }
        #expect(await soon { rig.run.height == page.whole(to: 300).count })   // 停下之后只接一次，接的是最后那帧
        #expect(rig.run.seams.count == 1)
        rig.bench.router.control(.finish, session: rig.bench.router.sessions[0].id)
        #expect(await task.value.isSuccess)
        await rig.close()
    }
    /// SES-10：跳页时停下提示，往回滚就接着拼。
    @Test func 滚动过快_黄框变虚线_往回滚一点恢复() async throws {
        let rig = try Rig(), task = try await rig.begin()
        await rig.grow(to: 300)
        rig.scroll(to: 1500)
        #expect(await soon { rig.hint == .lost } && rig.session.frameStyle == .dashed && rig.side.picture.isPaused)
        #expect(rig.hint!.strip(canUndo: true) { _ in } == nil)
        await rig.grow(to: 600)
        #expect(rig.session.frameStyle == .corners && !rig.side.picture.isPaused)
        rig.scroll(to: 100)
        #expect(await soon { rig.hint == .backward } && rig.session.frameStyle == .corners)
        await rig.grow(to: 700)
        rig.hints.run(.finish)
        #expect(await task.value.isSuccess)
        #expect(try rig.pixels(rig.results[0].picture) == page.whole(to: 700))
        await rig.close()
    }
    @Test func 撤回末段_预览与尺寸跟着退_再滚接着拼() async throws {
        let rig = try Rig(), task = try await rig.begin()
        await rig.grow(to: 300); await rig.grow(to: 600)
        rig.side.press("撤回末段")
        #expect(await soon { rig.run.height == page.whole(to: 300).count } && rig.run.seams.count == 1)
        rig.side.press("撤回末段")
        #expect(await soon { rig.run.seams.isEmpty && rig.hint == .begin } && !rig.run.canUndo && !rig.side.buttons[0].isEnabled)
        await rig.grow(to: 200)
        rig.side.press("完成")
        #expect(await task.value.isSuccess)
        #expect(try rig.pixels(rig.results[0].picture) == page.whole(to: 200))
        await rig.close()
    }
    /// 预览上看到的就是成图的末尾，接上、撤回之后都是。
    @Test func 预览画的与成图一致() async throws {
        let rig = try Rig(), task = try await rig.begin()
        #expect(rig.previewShows(0))
        await rig.grow(to: 300)
        #expect(rig.previewShows(300) && !rig.previewShows(324))   // 差一行字就看得出来
        await rig.grow(to: 700)
        #expect(rig.previewShows(700))
        rig.side.press("撤回末段")
        #expect(await soon { rig.run.seams.count == 1 })
        #expect(rig.previewShows(300))
        let shown = rig.side.picture, offscreen = Offscreen.host(rig.side, width: 180)
        #expect(shown.tall == 330 && offscreen.size == CGSize(width: 180, height: 12 + 330 + 10 + 15 + 10 + 32 + 10))
        #expect(shown.frame == CGRect(x: 12, y: 12, width: 156, height: 330))
        rig.side.press("取消")
        #expect(await soon { rig.asked == ["放弃这张长截图？"] })
        rig.bench.router.control(.finish, session: rig.bench.router.sessions[0].id)
        #expect(await task.value.isSuccess)
        await rig.close()
    }

    /// 撤回的那一刻正好又接上一段：谁先谁后都行，停下来之后预览、尺寸与成图是同一张。
    @Test func 撤回与接上前后脚_预览停在最后的样子() async throws {
        let rig = try Rig(), task = try await rig.begin(), take = try #require(rig.run.take)
        await rig.grow(to: 200)
        for turn in 0..<12 {
            await rig.grow(to: 400)
            rig.side.press("撤回末段")
            let limit = ContinuousClock.now + .seconds(20)
            if turn % 2 == 1 { while await take.progress.seams.count > 1, .now < limit { await Task.yield() } }   // 撤回刚生效、预览多半还没画
            rig.scroll(to: 500)
            let grown = page.whole(to: 500).count
            for _ in 0..<2000 where await take.progress.height != grown { try await Task.sleep(for: .milliseconds(5)) }
            try await Task.sleep(for: .milliseconds(50))
            let height = await take.progress.height, row = height == grown ? 500 : 400   // 先接上再撤的，剩下 400
            #expect(height == page.whole(to: row).count)
            #expect(await soon { rig.side.texts == ["360 × \(height)"] && rig.run.height == height && rig.side.picture.seams == rig.run.seams })
            #expect(rig.previewShows(row), "第 \(turn) 次，停在 \(row)")
            rig.side.press("撤回末段")
            #expect(await soon { rig.run.seams.count == 1 })
        }
        rig.side.press("取消"); rig.bench.router.control(.finish, session: rig.bench.router.sessions[0].id)
        #expect(await task.value.isSuccess)
        await rig.close()
    }

    /// 新的一段正在接的时候按撤回，每一次都要算数。
    @Test func 正在接的一瞬间按撤回_一次也不丢() async throws {
        let rig = try Rig(), task = try await rig.begin(), take = try #require(rig.run.take)
        await rig.grow(to: 200)
        for turn in 0..<8 {
            await rig.grow(to: 400)
            rig.scroll(to: 500)
            try await Task.sleep(for: .milliseconds(turn))
            rig.side.press("撤回末段")
            // 先撤的接成 200→500，先接的退回 400，都剩两条接缝；丢了就是三条。
            for _ in 0..<2000 where await take.progress.height == page.whole(to: 200).count { try await Task.sleep(for: .milliseconds(5)) }
            try await Task.sleep(for: .milliseconds(60))
            try #require(await take.progress.seams.count == 2, "第 \(turn) 次")
            rig.side.press("撤回末段")
            #expect(await soon { rig.run.seams.count == 1 })
        }
        rig.side.press("取消"); rig.bench.router.control(.finish, session: rig.bench.router.sessions[0].id)
        #expect(await task.value.isSuccess)
        await rig.close()
    }

    // MARK: 一直在动、重复

    @Test func 画面一直在动_缩小选区重新框() async throws {
        let rig = try Rig(), task = try await rig.begin()
        for step in 1...80 { rig.session.send(page.frame(at: step % 2).buffer, at: Double(step) / 30) }
        #expect(await soon { rig.hint == .moving })
        rig.hints.press("缩小选区")   // 只有首帧，没什么可丢的，不问
        #expect(await eventually { rig.live.plans.count == 2 } && rig.asked.isEmpty && rig.live.plans[1].target == Rig.region && rig.live.plans[1].note == nil)
        rig.live.cancel()
        #expect(await task.value.error == .cancelled)
        await rig.close()
    }
    @Test func 内容重复_可以撤回或完成() async throws {
        let same = Page(content: page.content[0..<960] + Page.lines([String](repeating: "相同的一行", count: 100)))
        let rig = try Rig(same), task = try await rig.begin()
        await rig.grow(to: 300)
        rig.scroll(to: 1500)
        #expect(await soon { rig.hint == .repeated })
        #expect(StatusStrip(rig.hint!.strip(canUndo: true) { _ in }!).names == ["完成", "撤回末段", "取消"])
        rig.hints.press("完成")
        #expect(await task.value.isSuccess && rig.results[0].picture.height == 900)
        await rig.close()
    }

    // MARK: 存不下、忙不过来

    @Test func 磁盘满了停下_腾出空间重试就接着拼() async throws {
        let rig = try Rig(), task = try await rig.begin()
        rig.work.pressure.setFree(0)
        var row = 0
        while rig.hint?.isStuck != true, row < page.end {
            row = min(page.end, row + 400)
            let height = page.whole(to: row).count
            rig.scroll(to: row)
            #expect(await soon { rig.run.height == height || rig.hint?.isStuck == true })
        }
        #expect(rig.hint == .stuck("磁盘已满") && rig.run.height < page.whole(to: row).count)
        rig.work.pressure.setFree(.max)
        rig.hints.press("重试")
        #expect(await soon { rig.hint == nil && rig.run.height == page.whole(to: row).count })
        rig.side.press("完成")
        #expect(await task.value.isSuccess)
        #expect(try rig.pixels(rig.results[0].picture) == page.whole(to: row))
        await rig.close()
    }
    @Test func 存得慢时请用户先别滚_存完就好() async throws {
        let rig = try Rig(), job = try rig.work.center.service(for: Owner(component: "test", ledger: Ledger())).begin("别的长图", .longCapture)
        let other = try await job.take(.longImage, bytes: WorkLane.longImage.maxBytes)
        let task = try await rig.prepare()
        rig.live.begin()
        #expect(await soon { rig.component?.run?.hint == .busy })
        other.release(); job.finish()
        #expect(await soon { rig.hint == .begin && rig.run.height == 600 })
        rig.side.press("取消"); _ = await task.value
        await rig.close()
    }

    /// 正撤回、正重试时按完成，等做完再交，不能因为忙就把整张丢掉。
    @Test func 刚按了撤回或重试就完成_照样交出成图() async throws {
        for command in [ScrollCommand.undo, .retry] {
            let rig = try Rig(), task = try await rig.begin()
            await rig.grow(to: 300); await rig.grow(to: 600)
            rig.hints.run(command); rig.hints.run(.finish)
            #expect(await task.value.isSuccess && rig.asked.isEmpty)
            #expect(rig.results[0].picture.height == page.whole(to: command == .undo ? 300 : 600).count)
            await rig.close()
        }
    }

    // MARK: 放弃

    @Test func 只有首帧时取消不问_接过才问_继续截照常() async throws {
        let rig = try Rig(), first = try await rig.begin()
        rig.side.press("取消")
        #expect(await first.value.error == .cancelled)
        #expect(rig.asked.isEmpty && rig.leftovers.isEmpty)
        let second = try await rig.begin()
        await rig.grow(to: 300)
        rig.side.press("取消")
        #expect(await soon { rig.asked == ["放弃这张长截图？"] } && rig.fakes.prompts.asked[0].detail == "已拼 \(page.whole(to: 300).count) 像素高，放弃后无法找回。")
        await rig.grow(to: 500)
        rig.press("discard", on: "放弃这张长截图？")
        rig.side.press("取消")
        #expect(await second.value.error == .cancelled)
        #expect(rig.results.isEmpty && rig.leftovers.isEmpty)
        await rig.close()
    }
    /// A35：重复触发只把正在截的亮出来。
    @Test func 再按一次只提醒在哪里() async throws {
        let rig = try Rig(), task = try await rig.begin()
        let again = try rig.bench.router.start(Invocation(action: ScrollComponent.start, source: .hotkey))
        _ = await again.value
        #expect(rig.session.reveals == 1 && rig.live.plans.count == 1)
        rig.side.press("取消"); _ = await task.value
        await rig.close()
    }
    /// 别处「回到长截图」、再按同一个键，都带回准备条；正弹着授权时不动，开始后带回的是控制条。
    @Test func 停在准备条上_带得回来() async throws {
        let rig = try Rig(), task = try await rig.prepare(), router = rig.bench.router, id = router.sessions[0].id
        #expect(router.canReveal(id))
        router.control(.reveal, session: id)
        _ = await (try router.start(Invocation(action: ScrollComponent.start, source: .hotkey))).value
        #expect(rig.live.reveals == 2 && rig.live.plans.count == 1)
        rig.live.isAside = true
        router.control(.reveal, session: id)
        #expect(rig.live.reveals == 2 && !router.canReveal(id))
        rig.live.isAside = false
        rig.live.begin()
        #expect(await soon { router.sessions.last?.status != nil })
        router.control(.reveal, session: id)
        #expect(rig.live.reveals == 2 && rig.session.reveals == 1 && router.canReveal(id))
        rig.side.press("取消"); _ = await task.value
        #expect(!router.canReveal(id))
        await rig.close()
    }
    /// 停在准备条上时带回准备条；又截上了就和头一遍一样，带回的是控制条。
    @Test func 缩小选区重来_准备条带得回来_截着时带回控制条() async throws {
        let rig = try Rig(), task = try await rig.begin(), router = rig.bench.router, id = router.sessions[0].id
        rig.hints.run(.shrink)
        #expect(await soon { rig.live.plans.count == 2 && rig.live.isPreparing } && router.canReveal(id))
        router.control(.reveal, session: id)
        #expect(rig.live.reveals == 1)
        rig.live.begin()
        #expect(await soon { rig.component?.run?.height == rig.page.viewport && rig.session.attached != nil })
        router.control(.reveal, session: id)
        #expect(rig.live.reveals == 1 && rig.session.reveals == 1 && router.canReveal(id) && router.sessions[0].isUnderway)
        rig.side.press("取消"); _ = await task.value
        #expect(!router.canReveal(id))
        await rig.close()
    }
    /// 头一遍停在收尾里，又到了准备条上。
    private func startAgain(_ rig: Rig, retaking: Bool) async throws -> Task<Result<Content, ActionError>, Never> {
        let router = rig.bench.router, task: Task<Result<Content, ActionError>, Never>
        if retaking {
            // 来的帧大小不对，一行也没拼上，停下就问要不要重新截。
            let first = rig.live.firstFrame
            rig.live.firstFrame = FakeLiveSession.pixels(width: 64, height: 64, format: kCVPixelFormatType_32BGRA)
            rig.press("again", on: "没有截到画面")
            task = try await rig.prepare()
            rig.live.begin()
            #expect(await soon { rig.component?.run?.isLive == true })
            router.control(.finish, session: router.sessions[0].id)
            #expect(await soon { rig.live.plans.count == 2 && rig.live.isPreparing } && rig.asked == ["没有截到画面"])
            rig.live.firstFrame = first
        } else {
            task = try await rig.begin()
            rig.hints.run(.shrink)
            #expect(await soon { rig.live.plans.count == 2 && rig.live.isPreparing })
        }
        #expect(router.sessions[0].isFinishing)
        return task
    }
    /// 重来的那一遍，菜单与快捷键的「完成」照样送到，而且只完成一次。
    @Test(arguments: [false, true]) func 重来的那一遍_不在收尾_完成得了(_ isRetake: Bool) async throws {
        let rig = try Rig(), task = try await startAgain(rig, retaking: isRetake), router = rig.bench.router, id = router.sessions[0].id
        rig.live.begin()
        #expect(await soon { rig.component?.run?.height == rig.page.viewport && rig.session.attached != nil })
        #expect(router.sessions[0].isUnderway && router.sessions[0].status == SessionStatus("360 × 600"))   // 标记只在开始时带一次
        await rig.grow(to: 300)
        let session = rig.session
        for _ in 0..<2 { router.control(.finish, session: id) }
        #expect(await eventually { session.state == .ended(.stopped) } && session.stops == 1)
        await session.stop()   // 上面没停下来时也要能走完，不卡住整套
        #expect(await task.value.isSuccess && rig.results.count == 1)
        #expect(try rig.pixels(rig.results[0].picture) == page.whole(to: 300))
        await rig.close()
    }
    /// 点了「开始」、首帧还没到就按完成：路由仍当它在收尾，照样当场作罢，与头一遍一样。
    @Test(arguments: [false, true]) func 首帧之前按完成_当场作罢(_ isAgain: Bool) async throws {
        let rig = try Rig(), task = isAgain ? try await startAgain(rig, retaking: false) : try await rig.prepare(), router = rig.bench.router, id = router.sessions[0].id
        rig.live.holdsStart = true
        rig.live.begin()
        let session = rig.session
        #expect(await eventually { session.isStarting } && router.sessions[0].isFinishing == isAgain)
        for _ in 0..<2 { router.control(.finish, session: id) }
        let isStopped = await eventually { session.state == .ended(.stopped) }
        #expect(isStopped)
        if !isStopped { task.cancel(); await session.stop() }   // 没停下来时也要能走完
        #expect(await task.value.error == .cancelled)
        #expect(rig.results.isEmpty && rig.asked.isEmpty && rig.leftovers.isEmpty && router.sessions.isEmpty)
        await rig.close()
    }
    /// 按过「完成」，重来的那一遍里还在路上的尺寸不会让「完成」又冒出来。
    @Test func 重来的那一遍真在拼接_迟到的尺寸与重复的完成都不算() async throws {
        let rig = try Rig(), task = try await startAgain(rig, retaking: false), router = rig.bench.router, id = router.sessions[0].id
        rig.live.begin()
        let session = rig.session
        #expect(await soon { router.sessions[0].isUnderway && rig.component?.run?.height == rig.page.viewport })
        let late = rig.run.call.report
        router.control(.finish, session: id)
        var stages: [Bool] = []
        let watch = router.changes.observe { if let now = router.sessions.first { stages.append(now.isFinishing) } }
        late(SessionStatus("360 × 900"))
        #expect(router.sessions[0].isFinishing && rig.component?.canFinish(id) == false)
        router.control(.finish, session: id)
        #expect(await eventually { session.state == .ended(.stopped) } && session.stops == 1)
        await session.stop()
        #expect(await task.value.isSuccess && rig.results.count == 1)
        #expect(stages.count > 1 && stages.allSatisfy { $0 }, "\(stages)")   // 进了收尾就没再出来
        _ = watch
        await rig.close()
    }

    // MARK: 不是用户停的

    @Test(arguments: [(LiveEnding.Reason.locked, "屏幕已锁定，长截图停了"), (.sleeping, "电脑睡眠，长截图停了"), (.displayRemoved, "显示器断开，长截图停了"), (.permissionRevoked, "录屏权限被关闭，长截图停了"), (.failed("x"), "截图出错，长截图停了")])
    func 被迫停下_已拼的都在_先说原因(_ reason: LiveEnding.Reason, _ title: String) async throws {
        let rig = try Rig(), task = try await rig.begin()
        await rig.grow(to: 300)
        rig.session.end(reason)
        #expect(await task.value.isSuccess)
        #expect(await soon { rig.asked == [title] } && rig.fakes.prompts.asked[0].detail == "已拼的 \(page.whole(to: 300).count) 像素高已保留。")
        #expect(await soon { (rig.results[0].window as? Unshown)?.shows == 1 })
        await rig.close()
    }
    @Test func 被迫停下_选放弃就删掉() async throws {
        let rig = try Rig(), task = try await rig.begin()
        rig.press("discard", on: "屏幕已锁定，长截图停了")
        rig.session.end(.locked)
        #expect(await task.value.isSuccess)
        #expect(await soon { rig.results.isEmpty } && rig.leftovers.isEmpty)
        await rig.close()
    }
    @Test func 没截到画面_可以重新截() async throws {
        let rig = try Rig(), task = try await rig.prepare()
        rig.live.nextStartError = .failed(.capture, "系统没有给画面")
        rig.press("again", on: "没有截到画面")
        rig.live.begin()
        #expect(await eventually { rig.live.plans.count == 2 } && rig.asked == ["没有截到画面"] && rig.fakes.prompts.asked[0].detail == "录制出错。" && rig.live.plans[1].target == Rig.region)
        rig.live.cancel()
        #expect(await task.value.error == .cancelled)
        await rig.close()
    }
    /// 走得到这里的每一种原因各是一整句，和改取字之前的中文一样。
    @Test(arguments: [(Missed.badFormat.error, nil, "画面格式不对。"), (Missed.unreadable.error, nil, "读不到画面。"), (Missed.nothing.error, nil, "没有截到画面。"),
                      (ActionError.failed(.capture, "窗口大小变了"), LiveFault.framingChanged, "窗口大小变了。")])
    func 没截到画面的原因各写整句(_ error: ActionError, _ fault: LiveFault?, _ sentence: String) async throws {
        let rig = try Rig(), task = try await rig.prepare()
        rig.live.nextStartError = error; rig.live.nextStartFault = fault
        rig.live.begin()
        #expect(await soon { rig.asked == ["没有截到画面"] } && rig.fakes.prompts.asked[0].detail == sentence)
        _ = await task.value
    }
    @Test func 临时文件夹建不了_照实说() async throws {
        let rig = try Rig(), task = try await rig.prepare()
        // 缓存目录换成一个普通文件，里面就建不了文件夹。
        let cache = try rig.fakes.folders.make(.cache, for: rig.id)
        try FileManager.default.removeItem(at: cache)
        try Data().write(to: cache)
        rig.live.begin()
        #expect(await soon { rig.asked == ["没有截到画面"] } && rig.fakes.prompts.asked[0].detail == "无法创建临时文件夹。")
        _ = await task.value
    }
    @Test func 首帧读不出来_说画面格式不对() async throws {
        let rig = try Rig()
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 360, 600, kCVPixelFormatType_32ARGB, nil, &buffer)
        rig.live.firstFrame = try #require(buffer)
        let task = try await rig.prepare()
        rig.live.begin()
        #expect(await soon { rig.asked == ["没有截到画面"] } && rig.fakes.prompts.asked[0].detail == "画面格式不对。")
        _ = await task.value
    }
    @Test func 分辨率变了先停下_重新预览后接着拼_不预览就完成() async throws {
        let rig = try Rig(), task = try await rig.begin()
        await rig.grow(to: 300)
        rig.session.changeFraming()
        #expect(await soon { rig.hint == .reframed })
        rig.hints.press("重新预览")
        #expect(await soon { rig.hint == nil && rig.session.state == .running })
        await rig.grow(to: 500)
        rig.session.changeFraming(); rig.session.confirms = false
        #expect(await soon { rig.hint == .reframed })
        rig.hints.press("重新预览")
        #expect(await task.value.isSuccess && rig.results[0].picture.height == page.whole(to: 500).count)
        await rig.close()
    }
    /// 停着时只有这一句带着继续的按钮，别的事都不能把它冲掉。
    @Test func 分辨率变了时撤回_提示还在_仍能继续() async throws {
        let rig = try Rig(), task = try await rig.begin()
        await rig.grow(to: 300); await rig.grow(to: 500)
        rig.session.changeFraming()
        #expect(await soon { rig.hint == .reframed })
        for left in [1, 0] {
            rig.side.press("撤回末段")
            #expect(await soon { rig.run.seams.count == left && rig.side.picture.seams.count == left })
            try await Task.sleep(for: .milliseconds(20))
            #expect(rig.hint == .reframed && rig.side.picture.isPaused)
        }
        rig.hints.press("重新预览")
        #expect(await soon { rig.hint == .begin && rig.session.state == .running })
        await rig.grow(to: 300)
        rig.side.press("完成")
        #expect(await task.value.isSuccess)
        #expect(try rig.pixels(rig.results[0].picture) == page.whole(to: 300))
        await rig.close()
    }
    @Test func 正在接时分辨率变了_接完提示还在() async throws {
        let rig = try Rig(), job = try rig.work.center.service(for: Owner(component: "test", ledger: Ledger())).begin("别的长图", .longCapture)
        let other = try await job.take(.longImage, bytes: WorkLane.longImage.maxBytes), task = try await rig.prepare()
        rig.live.begin()
        #expect(await soon { rig.component?.run?.hint == .begin })
        rig.session.changeFraming()
        #expect(await soon { rig.hint == .reframed })
        try await Task.sleep(for: .milliseconds(400))   // 过了该说「正在拼接，先别滚」的时候
        #expect(rig.hint == .reframed)
        other.release(); job.finish()
        #expect(await soon { rig.run.height == 600 })
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.hint == .reframed)
        rig.hints.press("重新预览")
        #expect(await soon { rig.hint == .begin && rig.session.state == .running })
        await rig.grow(to: 300)
        rig.side.press("取消"); rig.bench.router.control(.finish, session: rig.bench.router.sessions[0].id)
        #expect(await task.value.isSuccess)
        await rig.close()
    }
    /// 采集服务的确认条贴在选区下方，正是提示条的位置。
    @Test func 重新预览时提示条让开_答完再回来() async throws {
        let rig = try Rig(), task = try await rig.begin()
        rig.session.changeFraming()
        #expect(await soon { rig.hint == .reframed })
        rig.hints.press("重新预览")
        #expect(await soon { rig.hints.hint == .begin } && rig.hints.log == [.begin, .reframed, nil, .begin])
        rig.side.press("取消"); _ = await task.value
        await rig.close()
    }

    // MARK: 停用与残留

    @Test func 拼接中停用_选保存就存下_选放弃什么都不留() async throws {
        for decision in [UnsavedDecision.save, .discard] {
            let rig = try Rig(), task = try await rig.begin()
            await rig.grow(to: 300)
            await rig.close(decision)
            _ = await task.value
            #expect(rig.saved.count == (decision == .save ? 1 : 0))
            if decision == .save {
                let image = try #require(NSBitmapImageRep(data: Data(contentsOf: rig.fakes.files.folder.appending(path: rig.saved[0])))?.cgImage)
                #expect(Page.read(image) == page.whole(to: 300))
            }
        }
    }
    @Test func 上次意外退出留下的先清掉() async throws {
        let rig = try Rig(leftover: true)
        #expect(rig.leftovers.count == 1)
        let task = try await rig.prepare()
        #expect(rig.leftovers.isEmpty)
        rig.live.cancel(); _ = await task.value
    }
}
private extension ScrollHint { var isStuck: Bool { if case .stuck = self { true } else { false } } }
