import AppKit
import AVFoundation
@testable import CaptureScroll
import Contracts
@testable import LiveCapture
@testable import MacToolkit
@testable import RecordCommon
@testable import RecordGIF
@testable import RecordVideo
import SearchCommon
import SearchFiles
@testable import SearchIndex
@testable import SpeechDictation
import Testing

/// 真的录屏与真的听写装在一起，抢的是同一支麦克风。
@MainActor @Suite(.serialized) final class 录屏与听写抢麦克风 {
    private let folder = temporaryFolder(), bench: WholeApp
    init() throws {
        bench = try WholeApp(folder, "record", "speech")
        try bench.app.runtime.enable(["record.video", "speech.dictation"])
        let (dictation, _) = try bench.app.runtime.activate("speech.dictation")
        (dictation as! DictationComponent).environment = bench.talker.environment
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func dictate() throws -> Task<Result<Content, ActionError>, Never> { try bench.app.center.start(Invocation(action: DictationComponent.start, source: .menu)) }

    /// 暂停时麦克风仍是录屏的（VID-05）。
    @Test func 录屏开着麦_录着与暂停时听写都说被占_录屏不受影响_停了就能听写() async throws {
        let recording = try await bench.prepare(RecordVideo.start)
        bench.framing?.send(.defaultMicrophone)
        #expect(await bench.soon { self.bench.framing?.microphone != nil })
        #expect(await bench.begin() && bench.camera.config?.microphone == "mic")
        for isPaused in [false, true] {
            if isPaused { try await bench.press("record.pause"); #expect(await bench.soon { self.bench.bar?.content.phase == .paused }) }
            let result = await (try dictate()).value
            #expect(!result.isSuccess && bench.talker.tip == "录屏正在用麦克风" && bench.talker.mics.isEmpty)
            #expect(bench.bar?.content.phase == (isPaused ? .paused : .recording) && bench.app.center.sessions.map(\.action.id) == [RecordVideo.start])
        }
        try await bench.press("record.pause")
        #expect(await bench.soon { self.bench.bar?.content.phase == .recording } && bench.camera.starts == 2 && bench.camera.config?.microphone == "mic")
        await bench.feed(0.5)
        try await bench.press("record.stop")
        #expect(await recording.value.isSuccess)

        let talking = try dictate()
        #expect(await bench.soon { self.bench.talker.isListening })
        #expect(bench.asked.isEmpty)   // 只在浮条上说，不另弹窗
        talking.cancel(); _ = await talking.value
        #expect(await bench.soon { !self.bench.talker.isListening })
        await bench.video?.results.first?.discard()
    }
    @Test(arguments: ["取消", "不录麦克风"]) func 听写占着时开麦录屏_准备条上问_哪种都不打断听写(_ choice: String) async throws {
        let talking = try dictate()
        #expect(await bench.soon { self.bench.talker.isListening })
        let recording = try await bench.prepare(RecordVideo.start)
        bench.answers["听写正在用麦克风"] = choice
        bench.framing?.send(.defaultMicrophone)
        #expect(await bench.soon { self.bench.asked == ["听写正在用麦克风"] && self.bench.surfaces.last?.isAside == false })
        #expect(bench.framing?.microphone == nil && bench.talker.isListening && bench.talker.mics.count == 1)
        if choice == "不录麦克风" {
            #expect(await bench.begin() && bench.camera.config?.microphone == nil)
            await bench.feed(0.5)
            try await bench.press("record.stop")
            #expect(await recording.value.isSuccess && bench.talker.isListening)
            talking.cancel(); _ = await talking.value
        } else {
            // 听写说完，同一条准备条上就能打开了。
            talking.cancel(); _ = await talking.value
            bench.framing?.send(.defaultMicrophone)
            #expect(await bench.soon { self.bench.framing?.microphone != nil })
            #expect(await bench.begin() && bench.camera.config?.microphone == "mic")
            await bench.feed(0.5)
            try await bench.press("record.stop")
            #expect(await recording.value.isSuccess && bench.asked.count == 1)
        }
        await bench.video?.results.first?.discard()
        #expect(await bench.soon { self.bench.leftovers.isEmpty }, "\(bench.leftovers)")
    }
}

/// 四种采集各连做五轮，一轮比一轮多出来的在这里露馅。
@MainActor @Suite(.serialized) final class 连做五轮 {
    private let folder = temporaryFolder(), bench: WholeApp
    init() throws {
        bench = try WholeApp(folder, "capture", "record")
        try bench.app.runtime.enable(["capture.shot", "capture.scroll", "record.video", "record.gif"])
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
    private func clean(_ round: Int) async { #expect(await bench.soon { self.bench.leftovers.isEmpty }, "第 \(round) 轮：\(bench.leftovers)") }

    @Test func 截图() async throws {
        for round in 1...5 {
            let before = bench.board.changeCount
            #expect(await (try bench.start("capture.shot.region", target: nil)).value.isSuccess && bench.board.changeCount == before + 1)
            await clean(round)
        }
    }
    @Test func 长截图() async throws {
        for round in 1...5 {
            let task = try await bench.prepare(ScrollComponent.start)
            bench.framing?.send(.start)
            #expect(await bench.soon { self.bench.scroll?.run?.height == 600 })
            bench.camera.page(at: 400)
            #expect(await bench.soon { self.bench.scroll?.run?.height == 1000 })
            bench.app.center.control(.finish, session: try #require(bench.app.center.sessions.first?.id))
            #expect(await task.value.isSuccess)
            let result = try #require(bench.scroll?.results.last)
            try await result.saveNow()
            result.requestClose()
            #expect(await bench.soon { self.bench.scroll?.results.isEmpty == true } && bench.collect() == ["png"])
            await clean(round)
        }
    }
    @Test(arguments: [RecordVideo.start, RecordGIF.start]) func 录制(_ action: ActionID) async throws {
        for round in 1...5 {
            let task = try await bench.prepare(action)
            #expect(await bench.begin())
            await bench.feed(0.5)
            try await bench.press("record.stop")
            #expect(await task.value.isSuccess)
            if action == RecordVideo.start {
                let result = try #require(bench.video?.results.last)
                try await result.saveNow(); result.requestClose()
            } else {
                let result = try #require(bench.gif?.results.last)
                try await result.saveNow(); result.requestClose()
            }
            #expect(await bench.soon { self.bench.video?.results.isEmpty != false && self.bench.gif?.results.isEmpty != false } && bench.collect() == [action == RecordVideo.start ? "mp4" : "gif"])
            await clean(round)
        }
        #expect(bench.asked.isEmpty)
    }
}

/// 目录索引与录制一起：缺内存、缺磁盘时谁让谁，做完还剩不剩东西。
@MainActor @Suite(.serialized) final class 紧张时的让与还 {
    private static let files = 120
    private let folder = temporaryFolder(), bench: WholeApp
    init() throws {
        bench = try WholeApp(folder, "search", "record")
        let root = URL(filePath: SystemVolumes().locate(folder.path).map { $0.volume.path(of: $0.relative) }!).appending(path: "资料")
        for index in 0..<Self.files {
            let place = root.appending(path: "第\(index % 12)夹/报价\(index).txt")
            try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("内容".utf8).write(to: place)
        }
        let (volume, relative) = SystemVolumes().locate(root.path)!
        try FilesSettings.edit(bench.app.vault.preferences("search.files", version: 1)) { $0.roots = [RootRecord(title: "资料", path: root.path, volume: volume.key, relative: relative)] }
        // 照正式启动时做的；外观那一项会动整个应用，这里不要。
        bench.app.registered.filter { $0.plugin == "search" }.forEach { $0.launch(bench.app) }
        bench.app.resumer.start()
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
    private var root: RootStatus? { ((bench.app.runtime.liveInstance(of: "search.files") as? FilesComponent)?.fileIndex as? DirectoryIndex)?.roots.first }
    /// 成片里每一帧的时间，不解码。
    private func frames(of asset: AVURLAsset) async throws -> [Double] {
        let reader = try AVAssetReader(asset: asset), output = AVAssetReaderTrackOutput(track: try #require(try await asset.loadTracks(withMediaType: .video).first), outputSettings: nil)
        reader.add(output)
        #expect(reader.startReading())
        var times: [Double] = []
        while let sample = output.copyNextSampleBuffer() { if sample.numSamples > 0 { times.append(sample.presentationTimeStamp.seconds) } }
        return times
    }
    private func scanned() async -> Bool { await bench.soon { self.root?.display == .current } }

    /// LIT-04、A35：让出来的只有关着时留下的索引。
    @Test func 空间不足时让出关着的索引_收藏与待恢复的片段不动_再开重新扫() async throws {
        let app = bench.app
        try app.runtime.enable(["search.files"])
        #expect(await scanned() && root!.count >= Self.files)
        let clips = ClipLibrary(try app.data.directory(for: "record.video", kind: .recovery)), clip = try clips.begin(LiveGeometry(width: 160, height: 120, scale: 2, fps: 30), Paper.target, hasAudio: false)
        try Data("画面".utf8).write(to: clips.movie(clip))
        try Data("收藏".utf8).write(to: app.data.directory(for: "clipboard.history", kind: .content).appending(path: "history.sqlite"))
        let others = bench.stored.filter { !$0.hasPrefix("search.files/") }
        #expect(others.count == 3)
        await bench.squeeze()
        #expect(bench.stored.count > others.count && root?.display == .current)   // 开着的不让

        try await app.runtime.disable(["search.files"])
        #expect(bench.stored.count > others.count && bench.strain.listeners == 0)
        await bench.squeeze()
        #expect(bench.stored == others && app.ledger.entries().isEmpty)
        try app.runtime.enable(["search.files"])
        #expect(await scanned() && root!.count >= Self.files)
        try await app.runtime.disable(["search.files"])
    }

    /// A35：初扫、转动图、录屏、搜索赶在一起，编码又慢、内存与磁盘又紧。每轮收拾得干干净净，下一轮从头扫。
    @Test func 初扫_转动图_录屏_搜索一起来_五轮都归零() async throws {
        let app = bench.app
        try app.runtime.enable(["record.video", "record.gif"])
        let source = folder.appending(path: "第一轮录的.mp4")
        for round in 1...5 {
            bench.strain.set(free: 512 << 20)
            try app.runtime.enable(["search.files"])
            #expect(await bench.soon { self.root?.display == .deferred(.disk) })
            bench.strain.set([.memory], free: 512 << 20)
            #expect(await bench.soon { self.root?.display == .deferred(.memory) })
            let recording = try await bench.prepare(RecordVideo.start)
            #expect(await bench.begin())
            #expect(await bench.soon { self.root?.display == .deferred(.recording) } && DeferralReason.recording.text == "录屏结束后继续")

            var turning: Task<Void, any Error>?
            if round > 1 {
                try app.center.start(Invocation(action: RecordGIF.convert, source: .intake, input: .file(FileRef(source, grant: .openPanel))))
                #expect(await bench.soon { self.bench.gif?.results.count == 1 })
                let gif = try #require(bench.gif?.results.first)
                turning = Task { try await gif.saveNow() }
            }
            // 编码慢：待编码的额度一时全被占着，这几帧只能丢，之后接着写。
            let slow = try bench.work.begin("编码慢", .foreground)
            var full: Hold?
            #expect(await bench.soon { full = (try? slow.offer(.videoFrames, bytes: WorkLane.videoFrames.maxBytes)) ?? nil; return full != nil })
            #expect(try slow.offer(.videoFrames, bytes: 1) == nil)
            await bench.feed(0.4)
            full?.release(); slow.finish()

            let panel = SearchPanel(center: app.center, sources: app.makeSearchSources(), images: SearchImages(icon: { _ in nil }, preview: { _ in nil }), target: { nil }, ask: app.dialogs.show), model = panel.model
            model.open(); model.type("录屏")
            #expect(await bench.soon { !model.isLoading } && model.rows.contains { $0.item.title == "录屏" })
            await bench.feed(1)
            bench.strain.set()
            #expect(root?.display == .deferred(.recording) && bench.bar?.content.phase == .recording)

            try await bench.press("record.stop")
            #expect(await recording.value.isSuccess)
            #expect(await scanned() && root!.count >= Self.files)
            model.clear(); model.type("报价7")
            #expect(await bench.soon { !model.isLoading } && model.rows.contains { $0.item.title == "报价7.txt" })
            model.close()
            let clip = try #require(bench.video?.results.last)
            try await clip.saveNow()
            let saved = try #require(clip.savedURL), asset = AVURLAsset(url: saved), seconds = try await asset.load(.duration).seconds
            #expect(try await asset.load(.isPlayable) && seconds > 1 && seconds < 2.5, "\(seconds)")
            // 占着的那四帧丢了，时间没丢：第二帧仍在 0.5 秒处，后面的都还在整 0.1 秒上。
            let times = try await frames(of: asset)
            #expect(times.count > 2 && abs(times[1] - times[0] - 0.5) < 0.02 && times.allSatisfy { abs(($0 - times[0]) * 10 - (($0 - times[0]) * 10).rounded()) < 0.05 }, "\(times)")
            try await turning?.value
            clip.requestClose(); bench.gif?.results.first?.requestClose()
            #expect(await bench.soon { self.bench.video?.results.isEmpty == true && self.bench.gif?.results.isEmpty != false })
            if round == 1 { try FileManager.default.copyItem(at: saved, to: source) }
            #expect(bench.collect() == (round == 1 ? ["mp4"] : ["gif", "mp4"]))

            try await app.runtime.disable(["search.files"])
            #expect(await bench.soon { self.bench.leftovers.allSatisfy { $0 == "账上：目录索引" || $0.hasPrefix("文件：search.files/") } }, "第 \(round) 轮：\(bench.leftovers)")
            await bench.squeeze()
            #expect(bench.leftovers.isEmpty, "第 \(round) 轮：\(bench.leftovers)")
        }
        #expect(bench.asked.isEmpty)
    }
}
extension Result { fileprivate var isSuccess: Bool { if case .success = self { true } else { false } } }
