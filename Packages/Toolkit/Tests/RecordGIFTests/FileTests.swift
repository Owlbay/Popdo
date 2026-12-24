import AVFoundation
import Contracts
import Foundation
import RecordCommon
@testable import RecordGIF
import Synchronization
import Testing

@Suite struct 从视频到动图 {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "GIFTests-\(UUID().uuidString)")
    private var source: URL { folder.appending(path: "源.mp4") }
    private var made: URL { folder.appending(path: "成品.gif") }
    private func done() { try? FileManager.default.removeItem(at: folder) }
    private func export(_ video: VideoFile, _ range: Range<Duration>, _ options: GIFOptions = GIFOptions()) async throws -> Decoded {
        try await GIFExport(video, range, options).write(to: made) { _ in }
        return try #require(Decoded(try Data(contentsOf: made)))
    }

    @Test(arguments: [(5, 20, 10), (10, 10, 20), (15, 7, 28)]) func 三种帧率_时长不变(rate: (fps: Int, delay: Int, count: Int)) async throws {
        defer { done() }
        try await Material.video(at: stride(from: 0, to: 2, by: 1.0 / 30).map { $0 }, end: 2, to: source)
        let video = try #require(await VideoFile.open(source)), gif = try await export(video, .zero..<video.duration, GIFOptions(fps: rate.fps))
        #expect(gif.count == rate.count && gif.delays.allSatisfy { abs($0 * 100 - Double(rate.delay)) < 0.01 } && abs(gif.seconds - 2) <= 0.07)
        #expect((gif.width, gif.height) == (120, 80))   // 源比最小一档还小，不放大
    }
    /// 每帧画的是那一刻的画面，15 帧时也不越走越偏。对照的是系统在那一刻截出来的图。
    @Test func 每一帧都是那一刻的() async throws {
        defer { done() }
        try await Material.video(at: (0..<40).map { Double($0) / 10 }, end: 4, to: source) { UInt8(40 + Int($0 * 10 + 0.5) * 2 % 5 * 40) }
        let video = try #require(await VideoFile.open(source)), gif = try await export(video, .seconds(1)..<Duration.seconds(4), GIFOptions(fps: 15)), stills = video.stills()
        #expect(gif.count == 42)
        for index in 0..<42 {
            let canvas = Canvas(width: 120, height: 80)
            canvas.draw(try await stills.image(at: .seconds(1) + .milliseconds(70) * index))
            #expect(abs(gif.gray(index) - Int(canvas.pixels[60 * 120 + 90] >> 8 & 0xFF)) <= 6, "第 \(index) 帧")
        }
    }
    /// 屏幕不动时录下来的帧很稀：取段从两帧中间开始，也要是那时屏幕上的样子。
    @Test func 稀疏的画面从中间开始取() async throws {
        defer { done() }
        try await Material.video(at: [0, 1, 6], end: 8, to: source) { $0 < 1 ? 60 : $0 < 6 ? 120 : 200 }
        let video = try #require(await VideoFile.open(source)), gif = try await export(video, .seconds(3)..<Duration.seconds(7))
        #expect(gif.count == 40 && [0, 29, 31].map { gif.gray($0) / 64 } == [2, 2, 3], "\([0, 29, 31].map { gif.gray($0) })")   // 三种亮度大约是 65、132、218
        #expect(abs(video.duration / .seconds(1) - 8) < 0.01)
    }
    @Test func 竖着拍的转正() async throws {
        defer { done() }
        // 顺时针转 90 度：左上角的黑块到右上角。
        try await Material.video((160, 80), at: [0, 0.5], end: 1, turned: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 80, ty: 0), hasCorner: true, to: source) { _ in 180 }
        let video = try #require(await VideoFile.open(source)), gif = try await export(video, .zero..<Duration.seconds(1))
        #expect((video.width, video.height, gif.width, gif.height) == (80, 160, 80, 160))
        #expect(gif.gray(5, x: 0.75, y: 0.25) < 30 && gif.gray(5, x: 0.25, y: 0.25) > 150 && gif.gray(5, x: 0.25, y: 0.75) > 150 && gif.gray(5, x: 0.75, y: 0.75) > 150)
    }
    @Test func 开头一小段没有画面的也打得开() async throws {
        defer { done() }
        try await Material.video(at: [0.3, 0.6], end: 1, to: source) { $0 < 0.5 ? 60 : 200 }
        let video = try #require(await VideoFile.open(source)), gif = try await export(video, .zero..<video.duration)
        #expect(gif.count == 10 && [0, 4, 8].map { gif.gray($0) / 64 } == [0, 0, 3], "\([0, 4, 8].map { gif.gray($0) })")
        #expect(try await video.stills().image(at: .zero).width == 120)
    }
    /// 声音比画面长的很常见，画面完了以后没有东西可取。
    @Test func 声音比画面长的_只算到画面完() async throws {
        defer { done() }
        try await Material.video(at: [0, 0.5], end: 1, soundUntil: 3, to: source)
        let video = try #require(await VideoFile.open(source)), gif = try await export(video, .zero..<video.duration)
        #expect(abs(video.duration / .seconds(1) - 1) < 0.05 && gif.count == 10)
    }
    @Test func 尺寸按长边缩_短边四舍五入() async throws {
        defer { done() }
        try await Material.video((1240, 760), at: [0], end: 1, to: source)
        let video = try #require(await VideoFile.open(source))
        #expect(GIFExport.size(of: video, longEdge: 960) == (960, 588) && GIFExport.size(of: video, longEdge: 640) == (640, 392) && GIFExport.size(of: video, longEdge: 480) == (480, 294))
        let gif = try await export(video, .zero..<Duration.seconds(1), GIFOptions(longEdge: 480, loops: false))
        #expect((gif.width, gif.height) == (480, 294) && gif.loops == nil)
    }
    @Test func 打不开的() async throws {
        defer { done() }
        #expect(await VideoFile.open(source) == nil)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("不是视频".utf8).write(to: source)
        #expect(await VideoFile.open(source) == nil)
        #expect(await VideoFile.open(URL(string: "https://example.com/a.mp4")!) == nil)
    }
    /// 画布反复用，透明处不能留着前面的画面。对照的是每次画在新画布上的。
    @Test func 带透明的视频_不留前面的画面() async throws {
        defer { done() }
        let source = folder.appending(path: "透明.mov")
        try await Material.clearVideo(frames: 10, to: source)
        let video = try #require(await VideoFile.open(source)), work = GIFExport(video, .zero..<Duration.seconds(1), GIFOptions()), stills = video.stills()
        try await work.write(to: made) { _ in }
        let gif = try #require(Decoded(try Data(contentsOf: made)))
        #expect(gif.count == 10)
        for index in 0..<gif.count {
            let bright = (0..<10).filter { gif.gray(index, x: (Double($0) + 0.5) / 10, y: 0.25) > 100 }
            #expect(bright == [index], "第 \(index) 帧亮的列")
            let canvas = Canvas(width: 160, height: 96)
            canvas.draw(try await stills.image(at: .milliseconds(100) * index))
            for column in 0..<10 { for y in [24, 72] {   // 下半截是半透明的
                let x = column * 16 + 8, shown = gif.gray(index, x: Double(x) / 160, y: Double(y) / 96), right = Int(canvas.pixels[y * 160 + x] >> 8 & 0xFF)
                #expect(abs(shown - right) <= 8, "第 \(index) 帧 \(x),\(y)：\(shown)，应为 \(right)")
            } }
        }
    }
    /// 影片可以只有目录，画面写着「在另一个文件里」。不跟过去读：那可能是用户没有交给我们的文件。
    @Test func 画面在另一个文件里的_不跟过去() async throws {
        defer { done() }
        let source = folder.appending(path: "源.mov"), pointer = folder.appending(path: "引用.mov")
        try await Material.clearVideo(frames: 5, to: source)
        try await Material.reference(to: source, at: pointer)
        // 影片本身是好的：不加限制就看得到那边的画面。
        #expect(try await AVAssetImageGenerator(asset: AVURLAsset(url: pointer)).image(at: .zero).image.width == 160)
        #expect(await VideoFile.open(source) != nil)
        #expect(await VideoFile.open(pointer) == nil)
    }
    /// 完成标准 1、3：到上限的一段也只占几帧的内存，不随长度涨。
    @Test func 导满30秒_内存不随帧数涨() async throws {
        defer { done() }
        try await Material.video((1280, 720), at: (0..<300).map { Double($0) / 10 }, end: 30, to: source)
        let video = try #require(await VideoFile.open(source)), work = GIFExport(video, .zero..<Duration.seconds(30), GIFOptions(fps: 15))
        #expect(work.count == 428)
        let peak = Peak()
        try await work.write(to: made) { part in peak.note(part) }
        let gif = try #require(Decoded(try Data(contentsOf: made)))
        #expect(gif.count == 428 && (gif.width, gif.height) == (960, 540) && gif.seconds < 30.001 && gif.seconds > 29.9)
        // 量的是整个进程，同时还有别的测试在导出；真按帧堆起来，光成品帧就有 890 MiB。
        #expect(peak.growth < 256 << 20, "从第 1 成到最后涨了 \(peak.growth >> 20) MiB")
    }
    @Test func 估的和实际差不太多() async throws {
        defer { done() }
        try await Material.video((640, 360), at: (0..<60).map { Double($0) / 10 }, end: 6, bar: { Int($0 * 90) }, to: source) { _ in 160 }
        let video = try #require(await VideoFile.open(source)), work = GIFExport(video, .zero..<Duration.seconds(6), GIFOptions())
        try await work.write(to: made) { _ in }
        let actual = Double(try Data(contentsOf: made).count), guess = Double(try await work.estimate())
        #expect(guess > actual * 0.6 && guess < actual * 1.6, "估 \(guess)，实际 \(actual)")
    }
    @Test func 取消停在两帧之间() async throws {
        defer { done() }
        try await Material.video(at: (0..<100).map { Double($0) / 10 }, end: 10, to: source)
        let video = try #require(await VideoFile.open(source)), work = GIFExport(video, .zero..<Duration.seconds(10), GIFOptions()), made = made
        let task = Task { try await work.write(to: made) { part in if part >= 0.1 { withUnsafeCurrentTask { $0?.cancel() } } } }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try Data(contentsOf: made).last != 0x3B)
    }
    /// 系统的读取器在机器很忙时偶尔再也不返回，也叫不醒。
    @Test func 读取器卡住_换一个接着读_一帧不差() async throws {
        defer { done() }
        try await Material.video(at: (0..<40).map { Double($0) / 10 }, end: 4, to: source) { UInt8(40 + Int($0 * 10 + 0.5) * 4) }
        let video = try #require(await VideoFile.open(source)), whole = try await export(video, .zero..<Duration.seconds(4)), calls = Mutex(0), gate = DispatchSemaphore(value: 0)
        let stuck = try await Frames.$patience.withValue(0.5) {
            try await Frames.$beforeDecoding.withValue({ if calls.withLock({ $0 += 1; return $0 == 15 }) { gate.wait() } }) { try await export(video, .zero..<Duration.seconds(4)) }
        }
        gate.signal()
        #expect(stuck.count == 40 && (0..<40).allSatisfy { abs(stuck.gray($0) - whole.gray($0)) <= 6 } && calls.withLock { $0 } > 40)
    }
    @Test func 读取器卡住时也能当场取消_一直卡住就报错() async throws {
        defer { done() }
        try await Material.video(at: (0..<20).map { Double($0) / 10 }, end: 2, to: source)
        let video = try #require(await VideoFile.open(source)), work = GIFExport(video, .zero..<Duration.seconds(2), GIFOptions()), gate = DispatchSemaphore(value: 0), made = made, isIn = Mutex(false)
        try await Frames.$beforeDecoding.withValue({ isIn.withLock { $0 = true }; gate.wait(); gate.signal() }) {
            let task = Task { try await work.write(to: made) { _ in } }
            #expect(await soon { isIn.withLock { $0 } })
            let began = ContinuousClock.now
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(ContinuousClock.now - began < .seconds(5))
            await #expect(throws: Frames.Stalled.self) { try await Frames.$patience.withValue(0.2) { try await work.write(to: made) { _ in } } }
        }
        gate.signal()
    }
    @Test func 不认识的偏好换成默认的() {
        #expect(GIFOptions(longEdge: 7, fps: 60, loops: false).checked == GIFOptions(loops: false) && GIFOptions() == GIFOptions(longEdge: 960, fps: 10, loops: true))
    }
}

/// 导出期间本进程多占了多少内存，从写完第一成算起。
private final class Peak: @unchecked Sendable {   // 只在导出的那一条线程上记，导完才读
    private var start = 0
    private(set) var growth = 0
    func note(_ part: Double) {
        guard part >= 0.1 else { return }
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        let now = Int(info.phys_footprint)
        if start == 0 { start = now }
        growth = max(growth, now - start)
    }
}
