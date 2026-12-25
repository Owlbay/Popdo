import AppKit
import Contracts
@testable import LiveCapture
import MicrophoneAccess
import Testing
import ToolkitTestSupport

private let sources = ["Packages/Toolkit/Sources/Services/LiveCapture"]

/// 写法见 `LookTests/LanguageRenderTests.swift`。
@MainActor @Suite(.serialized, .enabled(if: Gallery.canDraw, "用 shots.sh 出图时才跑，拉长版还要传还没搬的目录")) struct 各语言出图 {
    private static let items: [LiveBarItem] = [.segment(label: "Output", options: [.init(id: "video", title: "Video"), .init(id: "gif", title: "GIF")], selected: "video"), .button(id: "open", title: "Open Video…", symbol: "film")]
    private static let made = ["Output", "Video", "GIF", "Open Video…", "Built-in Display", "MacBook Pro Microphone", "Terminal", "Microsoft PowerPoint", "Logitech BRIO Ultra HD Webcam", "Too large. Make it smaller.", "Without your markup", "warning"]   // 最后一个是系统给三角图标的名字
    /// 1024 × 640 是还在卖的机型里能调到的最小一档。
    private func studio() -> Studio {
        let studio = Studio()
        studio.screens = [Studio.screen(name: "Built-in Display", width: 2048, height: 1280)]
        studio.windows = [Studio.window(7, CGRect(x: 640, y: 240, width: 1000, height: 700), app: "Terminal")]
        studio.devices = [MicrophoneDevice(id: "mic", name: "MacBook Pro Microphone")]
        studio.permissions.granted.insert(.microphone)
        return studio
    }
    private func draw(_ name: String, _ plan: LivePlan, in studio: Studio, _ change: (Framing) async throws -> Void = { _ in }) async throws {
        let result = studio.waiting(try await studio.prepare(plan)), framing = studio.framing
        try await change(framing)
        #expect(try Gallery.draw("LiveCaptureTests-\(name)", from: sources, made: Self.made) { Offscreen.host(FramingView(framing, screen: 0), width: 1024, height: 640) } == [])
        framing.send(.cancel)
        #expect(await result.value.failure == .cancelled)
    }
    private func region(_ rect: CGRect, _ studio: Studio) -> ScreenTarget { .region(rect, on: studio.screens[0].display) }

    @Test func 准备条与牌子() async throws {
        let studio = studio(), wide = region(CGRect(x: 400, y: 320, width: 1000, height: 600), studio)
        try await draw("区域", Studio.plan(target: wide, countsDown: true, items: Self.items), in: studio)
        try await draw("区域-声音都开", Studio.plan(target: wide, countsDown: true, items: Self.items), in: studio) { framing in
            framing.system = true
            framing.send(.defaultMicrophone)
            try #require(await eventually { framing.microphone != nil })
        }
        // 范围很窄、贴着屏幕右边时，条与牌子要整个留在屏幕里。
        let narrow = region(CGRect(x: 1960, y: 320, width: 60, height: 500), studio)
        try await draw("区域-很窄", Studio.plan(target: narrow, countsDown: true, items: Self.items), in: studio)
        try await draw("长截图-很窄", Studio.plan(target: narrow, audio: [], modes: [.region]), in: studio)
        try await draw("录不了", Studio.plan(target: wide, countsDown: true, items: Self.items, refusal: { _ in "Too large. Make it smaller." }), in: studio)
        try await draw("窗口", Studio.plan(target: .window(studio.windows[0].window), countsDown: true), in: studio)
        studio.windows = [Studio.window(7, CGRect(x: 640, y: 240, width: 1000, height: 700), app: "Microsoft PowerPoint")]
        studio.devices = [MicrophoneDevice(id: "mic", name: "Logitech BRIO Ultra HD Webcam")]
        try await draw("窗口-名称很长", Studio.plan(target: .window(studio.windows[0].window), countsDown: true, items: Self.items), in: studio) { framing in
            framing.system = true
            framing.send(.defaultMicrophone)
            try #require(await eventually { framing.microphone != nil })
        }
        try await draw("全屏", Studio.plan(target: .display(studio.screens[0].display), countsDown: true), in: studio)
    }
    @Test func 一句话的几种() async throws {
        let studio = studio(), wide = region(CGRect(x: 400, y: 320, width: 1000, height: 600), studio)
        try await draw("还没框选", Studio.plan(countsDown: true), in: studio)
        try await draw("还没选窗口", Studio.plan(countsDown: true), in: studio) { $0.choose(.window) }
        try await draw("先说清楚", Studio.plan(target: wide, note: "Without your markup"), in: studio)
        try await draw("倒计时", Studio.plan(target: wide, countsDown: true), in: studio) { framing in
            framing.send(.start)
            try #require(await eventually { framing.stage != .choosing })
        }
        try await draw("窗口关了", Studio.plan(target: .window(studio.windows[0].window)), in: studio) { framing in studio.windows = []; framing.refresh() }
    }
}
