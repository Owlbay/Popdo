import AVFoundation
import Contracts
import LiveCapture
@testable import RecordCommon
import Synchronization
import Testing
import ToolkitTestSupport
import WorkBudget

/// 真的编码、真的写盘，再读回来。
@MainActor @Suite struct 写成视频 {
    private func tracks(_ url: URL) async throws -> [AVMediaType: Double] {
        var found: [AVMediaType: Double] = [:]
        for track in try await AVURLAsset(url: url).load(.tracks) { found[track.mediaType] = try await track.load(.timeRange).duration.seconds }
        return found
    }

    @Test(arguments: [[], [.system], [.microphone], [.system, .microphone]] as [Set<LiveSource>])
    func 四种声音组合各自成片(_ sources: Set<LiveSource>) async throws {
        let rig = try WriterRig(sources)
        let writer = try await rig.open()
        await rig.feed(0..<3, system: sources.contains(.system) ? Material.sine(440) : nil, microphone: sources.contains(.microphone) ? Material.sine(1500) : nil)
        let summary = try await writer.finish(at: .seconds(3))
        #expect(summary == .init(isWhole: true, elapsed: .seconds(3), written: 90, dropped: 0))
        let tracks = try await tracks(rig.url)
        #expect(Set(tracks.keys) == (sources.isEmpty ? [.video] : [.video, .audio]))
        #expect(tracks.values.allSatisfy { abs($0 - 3) < 0.03 }, "\(tracks)")
        if !sources.isEmpty {
            let samples = try await Material.audio(of: rig.url)[24_000..<72_000]
            #expect((Material.strength(of: 440, in: samples) > 0.25) == sources.contains(.system))
            #expect((Material.strength(of: 1500, in: samples) > 0.25) == sources.contains(.microphone))
        }
        #expect(rig.events.allSatisfy { if case .level = $0 { true } else { false } } && rig.events.isEmpty == !sources.contains(.microphone))
        #expect(rig.ledger.entries().isEmpty)
        let format = try #require(try await AVURLAsset(url: rig.url).loadTracks(withMediaType: .video)[0].load(.formatDescriptions).first)
        #expect(format.mediaSubType == .h264 && format.dimensions.width == 160)
    }

    /// 完成标准 1。暂停的 3 秒由会话从时间里扣掉，这里停送 3 秒后从 5 秒处接着送，首帧还与上一帧同一时刻。
    @Test(arguments: [[], [.system], [.microphone], [.system, .microphone]] as [Set<LiveSource>])
    func 录五秒停三秒再录五秒_成片约十秒(_ sources: Set<LiveSource>) async throws {
        let rig = try WriterRig(sources), writer = try await rig.open()
        let system = sources.contains(.system) ? Material.sine(440) : nil, microphone = sources.contains(.microphone) ? Material.sine(1500) : nil
        await rig.feed(0..<5, system: system, microphone: microphone)
        rig.frame(5)
        try await Task.sleep(for: .milliseconds(300))   // 停着的时候什么都不来
        rig.frame(5)
        if let system { rig.sound(.system, at: 4.98, Material.sound(from: 4.98, seconds: 0.02, value: system)) }   // 段与段交界处的重叠
        if let microphone { rig.sound(.microphone, at: 4.98, Material.sound(from: 4.98, seconds: 0.02, channels: 1, value: microphone)) }
        await rig.feed(5..<10, system: system, microphone: microphone)
        let summary = try await writer.finish(at: .seconds(10))
        #expect(summary.dropped == 0 && summary.lostAudio == .zero)
        let tracks = try await tracks(rig.url), times = try await Material.frames(of: rig.url).map(\.time)
        #expect(Set(tracks.keys) == (sources.isEmpty ? [.video] : [.video, .audio]) && tracks.values.allSatisfy { abs($0 - 10) < 0.05 }, "\(tracks)")
        #expect(zip(times, times.dropFirst()).allSatisfy { $0 < $1 && $1 - $0 < 0.05 })   // 没有倒退，也没有留下空当
        guard !sources.isEmpty else { return }
        let samples = try await Material.audio(of: rig.url)
        #expect(samples.count >= 479_000)
        for part in [samples[48_000..<96_000], samples[336_000..<384_000]] {   // 前一段与后一段都只有选了的那几路
            #expect((Material.strength(of: 440, in: part) > 0.25) == sources.contains(.system) && (Material.strength(of: 1500, in: part) > 0.25) == sources.contains(.microphone))
        }
    }

    /// 完成标准 1 的十分钟。麦克风的时钟快万分之二，时间戳照实；画面每 60 秒闪一下，同一刻两路各响一声。
    @Test func 十分钟后音画仍对得上() async throws {
        let rig = try WriterRig([.system, .microphone]), writer = try await rig.open(LiveGeometry(width: 64, height: 64, scale: 2, fps: 10))
        func isMarked(_ time: Double) -> Bool { time.truncatingRemainder(dividingBy: 60) < 0.1 - 1e-6 }
        let dark = Material.frame(64, 64, luma: 30), bright = Material.frame(64, 64, luma: 220)
        let quiet = Material.sound(from: 0, seconds: 0.1) { _ in 0 }, beep = Material.sound(from: 0, seconds: 0.1, value: Material.sine(1000, 0.4))
        // 名义 48 kHz，实际每 0.1 秒多出 0.96 个采样点：每 25 块多送 24 个。
        let quietMic = Material.sound(from: 0, seconds: 0.1, channels: 1) { _ in 0 }, extraMic = Material.sound(from: 0, seconds: 4824.0 / 48_000, channels: 1) { _ in 0 }
        let beepMic = Material.sound(from: 0, seconds: 0.1, channels: 1, value: Material.sine(3000, 0.4))
        for step in 0..<6010 {
            let time = Double(step) / 10, marked = isMarked(time)
            rig.frame(time, marked ? bright : dark)
            rig.sound(.system, at: time, marked ? beep : quiet)
            rig.sound(.microphone, at: time, marked ? beepMic : step % 25 == 24 ? extraMic : quietMic)
            if step % 3 == 2 { await writer.settled() }
        }
        let summary = try await writer.finish(at: .seconds(601))
        #expect(summary.isWhole && summary.written == 6010 && summary.dropped == 0)
        let flashes = try await Material.frames(of: rig.url).filter { $0.luma > 128 }.map(\.time)
        #expect(flashes.count == 11)
        let samples = try await Material.audio(of: rig.url)
        #expect(abs(Double(samples.count) / 48_000 - 601) < 0.05)
        for flash in flashes {
            // 从闪光前半秒找起，各自的声音从哪一刻开始响。
            let from = max(0, Int((flash - 0.5) * 48_000)), window = samples[from..<min(samples.count, from + 48_000)]
            for frequency in [1000.0, 3000] {
                let onset = stride(from: window.startIndex, to: window.endIndex - 240, by: 48).first { Material.strength(of: frequency, in: samples[$0..<$0 + 240]) > 0.15 }
                let offset = try #require(onset).seconds - flash
                #expect(abs(offset) < 0.02, "\(flash) 秒处 \(frequency) Hz 差 \(offset)")
            }
        }
    }

    @Test func 静止画面每秒补写一次_最后一帧延续到停止() async throws {
        let rig = try WriterRig(), writer = try await rig.open()
        rig.frame(0)
        for tick in 1...80 { rig.frame(Double(tick) / 10, status: .idle); if tick % 10 == 0 { await writer.settled() } }
        let summary = try await writer.finish(at: .milliseconds(8600))
        #expect(summary.written == 1 && summary.elapsed == .milliseconds(8600))
        #expect(try await Material.frames(of: rig.url).count == 9)
        #expect(abs(try #require(await tracks(rig.url)[.video]) - 8.6) < 0.02)
    }

    @Test func 系统没送来的那一路按静音算_成片不短() async throws {
        let rig = try WriterRig([.system, .microphone]), writer = try await rig.open()
        await rig.feed(0..<4, system: Material.sine(440))   // 麦克风一直没有样本
        _ = try await writer.finish(at: .seconds(4))
        let tracks = try await tracks(rig.url)
        #expect(tracks.values.allSatisfy { abs($0 - 4) < 0.03 }, "\(tracks)")
        #expect(Material.strength(of: 440, in: try await Material.audio(of: rig.url)[48_000..<96_000]) > 0.25)
    }

    @Test func 开始时用户改成不录声音_成片没有音轨() async throws {
        let rig = try WriterRig([.system]), writer = try await rig.open()
        rig.sources = []   // 「不录系统声音」
        await rig.feed(0..<1)
        _ = try await writer.finish(at: .seconds(1))
        #expect(Set(try await tracks(rig.url).keys) == [.video])
    }

    /// 意外退出：不收尾，直接拿走盘上已有的。
    @Test func 录到一半的文件能播_重新封装后画面声音都在() async throws {
        let rig = try WriterRig([.system]), writer = try await rig.open()
        await rig.feed(0..<7, system: Material.sine(440))
        try await Task.sleep(for: .milliseconds(300))
        let library = ClipLibrary(rig.folder.appending(path: "recovery")), id = try library.begin(Material.geometry, FakeLiveCapture.region, hasAudio: true)
        try FileManager.default.copyItem(at: rig.url, to: library.movie(id))
        let found = await library.scan(), clip = try #require(found.clips.first)
        #expect(found.broken.isEmpty && !clip.isWhole && clip.hasAudio && clip.elapsed >= .seconds(4) && clip.elapsed <= .seconds(7), "\(clip.elapsed)")
        let out = rig.folder.appending(path: ".copy.partial")
        try await ClipLibrary.copy(clip, to: out)
        let mp4 = rig.folder.appending(path: "out.mp4")
        try FileManager.default.moveItem(at: out, to: mp4)
        let isFragmented = try await AVURLAsset(url: mp4).load(.containsFragments), tracks = try await tracks(mp4)
        #expect(!isFragmented && tracks.count == 2 && tracks.values.allSatisfy { abs($0 - clip.elapsed / .seconds(1)) < 0.1 }, "\(tracks)")
        await writer.cancel()
    }

    @Test func 一帧都没有_不留文件() async throws {
        let rig = try WriterRig([.system]), writer = try await rig.open()
        await #expect(throws: ActionError.failed(.capture, "没有录到画面")) { try await writer.finish(at: .zero) }
        #expect(!FileManager.default.fileExists(atPath: rig.url.path) && rig.ledger.entries().isEmpty)
    }

    @Test func 放弃就删文件_重复收尾只做一次() async throws {
        let rig = try WriterRig(), writer = try await rig.open()
        await rig.feed(0..<1)
        await writer.cancel()
        #expect(!FileManager.default.fileExists(atPath: rig.url.path))
        await #expect(throws: ActionError.cancelled) { try await writer.finish(at: .seconds(1)) }

        let other = try WriterRig(), second = try await other.open()
        await other.feed(0..<1)
        async let first = second.finish(at: .seconds(1)), again = second.finish(at: .seconds(9))
        let (a, b) = try await (first, again)
        #expect(a == b)
        other.frame(2)   // 迟到的帧不进来
        #expect(try await Material.frames(of: other.url).count == 30 && other.ledger.entries().isEmpty)
    }

    @Test func 文件建不出来当场报错() async throws {
        let rig = try WriterRig()
        try FileManager.default.removeItem(at: rig.folder)
        await #expect(throws: ActionError.failed(.capture, "录制出错")) { try await rig.open() }
    }

    @Test func 录大屏的尺寸编码器收得下_一帧放不进上限的不收() async throws {
        #expect(ClipWriter.takes(LiveGeometry(width: 6016, height: 3384, scale: 2, fps: 30)) && ClipWriter.takes(LiveGeometry(width: 16, height: 16, scale: 2, fps: 30)))
        #expect(!ClipWriter.takes(LiveGeometry(width: 9600, height: 7200, scale: 2, fps: 30)))
        #expect(ClipWriter.accepts(4096, 2304) && ClipWriter.accepts(16, 16) && ClipWriter.accepts(4096, 16) && ClipWriter.accepts(16, 2304))   // 不试就放行的，编码器真的收
        let rig = try WriterRig(), writer = try await rig.open(LiveGeometry(width: 6016, height: 3384, scale: 2, fps: 30)), frame = Material.frame(6016, 3384)
        for index in 0..<5 { rig.frame(Double(index) / 30, frame); await writer.settled() }
        #expect(try await writer.finish(at: .seconds(0.2)).written == 5)
        #expect(MovieFile.bitRate(1920, 1080) == 8_294_400 && MovieFile.bitRate(6016, 3384) == 40_000_000)
    }
    /// 拖框时每动一下就问一遍，不能每次都建编码会话。
    @Test func 常见的大小不试编码器_同一个大小只试一次() {
        let tried = Mutex<[[Int]]>([]), gate = SizeGate { width, height in tried.withLock { $0.append([width, height]) }; return width < 6000 }
        for width in stride(from: 16, through: 4096, by: 8) { #expect(gate.takes(width, 2304)) }
        #expect(!gate.takes(9600, 7200) && tried.withLock(\.isEmpty))
        #expect(gate.takes(5120, 2880) && gate.takes(5120, 2880) && !gate.takes(6016, 3384) && !gate.takes(6016, 3384) && gate.takes(2880, 5120) && gate.takes(8, 8))
        #expect(tried.withLock { $0 } == [[5120, 2880], [6016, 3384], [2880, 5120], [8, 8]])
    }
}
extension Int { fileprivate var seconds: Double { Double(self) / 48_000 } }

/// 编码与写盘换成替身：慢、写满、出错。
@MainActor @Suite struct 跟不上与写不下 {
    private static let full = NSError(domain: AVFoundationErrorDomain, code: AVError.unknown.rawValue, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])
    private func queued(_ writer: ClipWriter) async { try? await Task.sleep(for: .milliseconds(20)) }

    /// 完成标准 4：帧数与字节的峰值、时间戳。
    @Test func 编码慢时至多排三张_丢帧不丢时间() async throws {
        let rig = try WriterRig(), file = ScriptedFile(), writer = try await rig.open(file)
        rig.frame(0); await queued(writer)
        file.isSlow = true
        var peak = (count: 0, bytes: 0)
        for index in 1...10 {
            rig.frame(Double(index) / 30)
            let held = rig.waiting()
            peak = (max(peak.count, held.count), max(peak.bytes, held.reduce(0) { $0 + $1.bytes }))
        }
        #expect(peak.count == 3 && peak.bytes == 3 * Material.frame().decodedBytes && peak.bytes <= 96 << 20)
        await queued(writer)
        file.isSlow = false
        rig.frame(11.0 / 30); await queued(writer)   // 额度在它来时还没让出来，这一帧也丢
        rig.frame(12.0 / 30); await queued(writer)
        let summary = try await writer.finish(at: .seconds(0.5))
        #expect(file.times.map { Int(($0 * 30).rounded()) } == [0, 1, 2, 3, 12] && file.end == 0.5)
        #expect(summary == .init(isWhole: true, elapsed: .seconds(0.5), written: 5, dropped: 8))
        #expect(rig.ledger.entries().isEmpty && rig.events.isEmpty)
    }
    @Test func 大画面先碰到字节上限() async throws {
        let rig = try WriterRig(), file = ScriptedFile(), writer = try await rig.open(file), big = Material.frame(7680, 5120)   // 约 56 MiB
        file.isSlow = true
        for index in 0..<4 { rig.frame(Double(index) / 30, big) }
        #expect(rig.waiting().count == 1 && rig.waiting().reduce(0) { $0 + $1.bytes } <= 96 << 20)
        await writer.cancel()
        #expect(rig.ledger.entries().isEmpty && file.isCancelled)
    }
    @Test func 三秒里丢掉一半以上就停_保留已写的() async throws {
        let rig = try WriterRig(), file = ScriptedFile(), writer = try await rig.open(file)
        for index in 0..<90 { rig.frame(Double(index) / 30); await writer.settled() }
        file.isSlow = true
        for index in 90..<160 { rig.frame(Double(index) / 30) }
        #expect(await eventually { rig.events == [.failed(.overloaded)] })
        file.isSlow = false
        rig.frame(6)   // 停了以后不再收
        let summary = try await writer.finish(at: .seconds(5))
        #expect(summary.isWhole && file.times.count == 93 && file.times.last! < 3.2)
    }
    @Test func 画面很少时偶尔丢一帧不算跟不上() async throws {
        let rig = try WriterRig(), file = ScriptedFile(), writer = try await rig.open(file)
        rig.frame(0); await writer.settled()
        file.isSlow = true
        for second in 1...8 { rig.frame(Double(second)); await queued(writer) }
        #expect(rig.events.isEmpty)
        await writer.cancel()
    }
    @Test func 声音写不进去满两秒就停_不静默漏音() async throws {
        let rig = try WriterRig([.system]), file = ScriptedFile(), writer = try await rig.open(file)
        rig.frame(0)
        file.isSlowAudio = true
        for step in 0..<19 { rig.sound(.system, at: Double(step) / 10, Material.sound(from: Double(step) / 10, seconds: 0.1) { _ in 0 }) ; await queued(writer) }
        #expect(rig.events.isEmpty)
        for step in 19..<23 { rig.sound(.system, at: Double(step) / 10, Material.sound(from: Double(step) / 10, seconds: 0.1) { _ in 0 }); await queued(writer) }
        #expect(await eventually { rig.events == [.failed(.overloaded)] })
        file.isSlowAudio = false
        _ = try await writer.finish(at: .seconds(2.3))
        #expect(file.blocks == Int((2.3 * 48_000 / 1024).rounded(.up)))   // 攒着的一块没丢
    }
    /// 完成标准 4：磁盘耗尽。
    @Test func 写到一半盘满_报盘满_文件留着() async throws {
        let rig = try WriterRig(), file = ScriptedFile(), writer = try await rig.open(file)
        file.breaksAt = (31, Self.full)
        for index in 0..<60 { rig.frame(Double(index) / 30); await queued(writer) }
        #expect(await eventually { rig.events == [.failed(.diskFull)] })
        let summary = try await writer.finish(at: .seconds(1))
        #expect(!summary.isWhole && summary.written == 31 && !file.isCancelled && rig.ledger.entries().isEmpty)
    }
    /// LIT-03：编码器一直不收也要在限定时间里收尾，已写的都在，缺了多少声音说得出来。
    @Test func 收尾时编码器一直不收_到时就封_缺的声音记着() async throws {
        #expect(ClipWriter.Patience().drain == .seconds(5))
        let rig = try WriterRig([.system]), file = ScriptedFile(), writer = try await rig.open(file, patience: .init(drain: .milliseconds(200)))
        func second(_ from: Int) async { for step in from * 10..<from * 10 + 10 { let at = Double(step) / 10; rig.frame(at); rig.sound(.system, at: at, Material.sound(from: at, seconds: 0.1) { _ in 0 }); await queued(writer) } }
        await second(0)
        let written = file.times.count
        file.isSlow = true; file.isSlowAudio = true
        await second(1)
        let start = ContinuousClock.now, summary = try await writer.finish(at: .seconds(2))
        #expect(ContinuousClock.now - start < .seconds(3))
        #expect(summary.isWhole && summary.written == written && file.times.count == written && summary.dropped == 10 && file.end == 2)
        #expect(abs(summary.lostAudio / .seconds(1) - (2 - Double(file.blocks) * 1024 / 48_000)) < 0.03, "\(summary)")
        #expect(rig.ledger.entries().isEmpty && rig.waiting().isEmpty)
    }
    /// 队列里积压太多而丢下的也算，慢一会儿又跟上的不算。
    @Test func 积压太多丢下的声音也记着_跟上了就没有缺() async throws {
        let rig = try WriterRig([.system]), file = ScriptedFile(), writer = try await rig.open(file)
        rig.frame(0)
        rig.sound(.system, at: 0, Material.sound(from: 0, seconds: 2.5) { _ in 0 })
        #expect(await eventually { rig.events == [.failed(.overloaded)] })
        #expect(try await writer.finish(at: .seconds(2.5)).lostAudio == .seconds(2.5))

        let other = try WriterRig([.system]), slow = ScriptedFile(), second = try await other.open(slow)
        other.frame(0); await queued(second)
        slow.isSlow = true; slow.isSlowAudio = true
        other.frame(0.5); other.sound(.system, at: 0, Material.sound(from: 0, seconds: 1) { _ in 0 }); await queued(second)
        let finishing = Task { try await second.finish(at: .seconds(1)) }
        try await Task.sleep(for: .milliseconds(100))
        slow.isSlow = false; slow.isSlowAudio = false
        let summary = try await finishing.value
        #expect(summary.written == 2 && summary.lostAudio == .zero)
    }
    /// 系统的封装没有上限。等过了头，已写的照恢复那条路给出去；封装晚些时候又写起来，也动不到给出去的那一份。
    @Test func 封装一直不回来_限时返回_已写的能播能存_之后不再变() async throws {
        #expect(ClipWriter.Patience().seal == .seconds(10))
        let rig = try WriterRig([.system]), library = ClipLibrary(rig.folder), id = try library.begin(Material.geometry, FakeLiveCapture.region, hasAudio: true), gate = Gate()
        rig.place = library.movie(id)
        let writer = try await rig.open(StuckFile(rig.url, gate), patience: .init(seal: .milliseconds(200)))
        await rig.feed(0..<5, system: Material.sine(440))
        try await Task.sleep(for: .milliseconds(300))
        let start = ContinuousClock.now, summary = try await writer.finish(at: .seconds(5))
        #expect(ContinuousClock.now - start < .seconds(3) && !summary.isWhole && rig.ledger.entries().isEmpty)
        let clip = try await library.finish(id), given = try Data(contentsOf: clip.url)
        #expect(!clip.isWhole && clip.hasAudio && clip.elapsed >= .seconds(2) && clip.elapsed <= .seconds(5), "\(clip.elapsed)")
        // 只到最后一个写全的分片，少了的要说。封好了的只看声音，不满 0.1 秒听不出来。
        #expect(clip.elapsed < summary.elapsed && summary.gap(in: clip) == "最后几秒可能缺失")
        var sealed = clip, quiet = summary
        sealed.isWhole = true
        #expect(summary.gap(in: sealed) == nil)
        quiet.lostAudio = .milliseconds(99)
        #expect(quiet.gap(in: sealed) == nil)
        quiet.lostAudio = .milliseconds(100)
        #expect(quiet.gap(in: sealed) == "结尾缺了一段声音" && quiet.gap(in: clip) == "最后几秒可能缺失")
        #expect(try FileManager.default.contentsOfDirectory(atPath: clip.url.deletingLastPathComponent().path).sorted() == ["clip.mp4", "manifest.json"])
        gate.open()
        try await Task.sleep(for: .milliseconds(500))
        #expect(try Data(contentsOf: clip.url) == given)
        let out = rig.folder.appending(path: "out.mp4")
        try await ClipLibrary.copy(clip, to: out)
        let frames = try await Material.frames(of: out).count, samples = try await Material.audio(of: out).count
        #expect(frames >= 60 && samples >= 90_000)
    }
    @Test func 写入器的其他错误与一开始就出错() async throws {
        let rig = try WriterRig(), file = ScriptedFile(), writer = try await rig.open(file)
        file.failure = CocoaError(.fileWriteUnknown)
        rig.frame(0)
        #expect(await eventually { rig.events == [.failed(.broken)] })
        await #expect(throws: ActionError.failed(.capture, "录制出错")) { try await writer.finish(at: .zero) }
        #expect(ClipWriter.reason(for: CocoaError(.fileWriteOutOfSpace)) == .diskFull && ClipWriter.reason(for: AVError(.diskFull)) == .diskFull && ClipWriter.reason(for: Self.full) == .diskFull)
    }
    @Test func 剩余空间_还早不提_不足五分钟提醒_见底就停() async throws {
        let rig = try WriterRig(), file = ScriptedFile(), left = Free()
        // 每 5 秒写 5 MB，也就是每分钟 60 MB。
        let writer = try await rig.open(file) { await left.value }
        func step(_ second: Int) async throws {
            try Data(count: second * 1_000_000).write(to: rig.url)
            for frame in 0..<30 { rig.frame(Double(second - 1) + Double(frame + 1) / 30); if frame % 3 == 0 { await writer.settled() } }
            if second % 5 == 0 { try await Task.sleep(for: .milliseconds(60)) }
        }
        await left.set(ClipWriter.reserve + 3_000_000_000)
        for second in 1...5 { try await step(second) }
        #expect(rig.events.isEmpty)
        await left.set(ClipWriter.reserve + 130_000_000)
        for second in 6...10 { try await step(second) }
        #expect(await eventually { rig.events == [.room(minutes: 2)] })
        for second in 11...15 { try await step(second) }
        #expect(rig.events.count == 1)   // 数字没变不重复说
        await left.set(ClipWriter.reserve - 1)
        for second in 16...20 { try await step(second) }
        #expect(await eventually { rig.events == [.room(minutes: 2), .failed(.diskFull)] })
        #expect(try await writer.finish(at: .seconds(20)).isWhole)   // 留的那一点够把索引写完
    }
    @Test func 暂存盘的剩余_先让缓存腾地方_腾不出来就是没有() async throws {
        let rig = try WriterRig(), workload = WorkCenter(pressure: rig.pressure).service(for: rig.ledger.host)
        #expect(try #require(await ClipWriter.room(at: rig.folder, workload)) > 0)
        rig.pressure.setFree(1000)
        #expect(await ClipWriter.room(at: rig.folder, workload) == 0)
    }
}
private actor Free { var value: Int64 = 0; func set(_ new: Int64) { value = new } }
