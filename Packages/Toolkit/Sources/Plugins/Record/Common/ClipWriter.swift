import AVFoundation
import Contracts
import LiveCapture
import Synchronization
import VideoToolbox
import Words

/// 把一次实时采集写成一个 MP4。直接作为 `LiveSink` 交给会话，录屏与录动图共用。
///
/// 收帧的方法只入队，编码、混音、写盘都在自己的串行队列上；队列上的状态不用锁，两边都要看的 `intake` 用锁。
/// 跟不上时丢画面不丢时间：后面的帧仍带自己的时间戳。声音一概不丢，攒满 2 秒就判为处理不过来。
public final class ClipWriter: LiveSink, @unchecked Sendable {
    /// 不得不停下来的原因。已经写出的部分都还在。
    public enum Failure: Sendable, Equatable { case overloaded, diskFull, broken }
    public enum Event: Sendable, Equatable {
        /// 至多一次。收到后应停止会话，再 `finish`。
        case failed(Failure)
        /// 照现在的速度还能录多少分钟；nil 即还早，不必提。只在变了时发。
        case room(minutes: Int?)
        /// 麦克风音量，0 到 1，每秒 10 次。
        case level(Float)
    }
    public struct Summary: Sendable, Equatable {
        /// 已封装成普通 MP4。为假时文件仍是分片的，能播，存出去要重新封装。
        public var isWhole: Bool
        public var elapsed: Duration
        /// 收到的画面里写进去的与丢掉的，不含为静止画面补写的。
        public var written: Int, dropped: Int
        /// 结尾有这么长的声音没写进去：编码器一直不收，或积压太多。画面与声音一起断在出错那一刻的不算。
        public var lostAudio = Duration.zero
        /// 要告诉用户结尾缺了什么。交出去的没封好就只到最后一个写全的分片，画面声音可能都缺，不再单说声音；声音不满 0.1 秒听不出来。
        public func gap(in clip: Clip) -> String? { !clip.isWhole ? tr("最后几秒可能缺失") : lostAudio >= .milliseconds(100) ? tr("结尾缺了一段声音") : nil }
    }
    /// 收尾时至多等多久。
    struct Patience: Sendable {
        /// 等编码器收下排着的。
        var drain = Duration.seconds(5)
        /// 等系统封装，它自己没有上限。
        var seal = Duration.seconds(10)
    }
    /// 给收尾写索引留的。低于它就停。
    static let reserve: Int64 = 256 << 20

    // 两边都要看的。
    private struct Intake { var isOpen = true; var isFirst = true; var audioBacklog = 0.0 }
    private let intake = Mutex(Intake())
    private let queue = DispatchQueue(label: "local.popdo.clip", qos: .userInitiated)
    private let url: URL, fps: Int, job: any WorkJob, patience: Patience
    private let sources: @MainActor @Sendable () -> Set<LiveSource>, room: @Sendable () async -> Int64?, send: @MainActor @Sendable (Event) -> Void
    private let make: @Sendable (Set<LiveSource>) throws -> any ClipFile

    // 以下只在队列上用。
    private struct Pending { let buffer: CVPixelBuffer, time: CMTime, hold: Hold?, isNew: Bool }
    private var file: any ClipFile, opened: Set<LiveSource>, mixer: AudioMixer?
    private var pending: [Pending] = [], blocks: [CMSampleBuffer] = []
    /// 画面不动时照它再写一次。它要么还在排队，要么已经写过，所以一共至多攥着 3 张。
    private var last: CVPixelBuffer?, lastTime = CMTime.invalid
    private var written = 0, dropped = 0, lostAudio = 0.0, failure: Failure?
    /// 最近 3 秒收到的画面，丢了没有。
    private var recent: [(time: Double, isDropped: Bool)] = []
    private var levelTime = 0.0, checkTime = 0.0, isChecking = false, minutes: Int?
    /// 最近 30 秒里文件有多大。
    private var sizes: [(time: Double, bytes: Int64)] = [(0, 0)]
    private let closing = Mutex<Task<Result<Summary, ActionError>, Never>?>(nil)

    /// - Parameters:
    ///   - sources: 实际录哪几路。开始时某一路起不来，用户可以选不录，所以首帧到时再问一次；一路都没有就不建音轨。
    ///   - job: 待编码的画面经它记账，全应用合计至多 3 张、96 MiB（LIT-03）。
    ///   - room: 暂存盘还剩多少，每 5 秒问一次，见 `room(at:)`。查不到返回 nil。
    ///   - onEvent: 在主线程上依次调用。
    public convenience init(url: URL, geometry: LiveGeometry, sources: @escaping @MainActor @Sendable () -> Set<LiveSource>, job: any WorkJob,
                            room: @escaping @Sendable () async -> Int64?, onEvent: @escaping @MainActor @Sendable (Event) -> Void) async throws(ActionError) {
        try await self.init(url: url, fps: geometry.fps, sources: sources, job: job, room: room, onEvent: onEvent) { sources in
            try MovieFile(url: url, width: geometry.width, height: geometry.height, hasAudio: !sources.isEmpty)
        }
    }
    init(url: URL, fps: Int, patience: Patience = Patience(), sources: @escaping @MainActor @Sendable () -> Set<LiveSource>, job: any WorkJob, room: @escaping @Sendable () async -> Int64?,
         onEvent: @escaping @MainActor @Sendable (Event) -> Void, make: @escaping @Sendable (Set<LiveSource>) throws -> any ClipFile) async throws(ActionError) {
        self.url = url; self.fps = fps; self.patience = patience; self.sources = sources; self.job = job; self.room = room; send = onEvent; self.make = make
        opened = await sources()
        do { file = try await Self.open(make, opened) } catch { throw Self.explain(error) }
        mixer = opened.isEmpty ? nil : AudioMixer(opened)
    }
    /// 建编码器要几十毫秒，不占主线程。
    @concurrent private static func open(_ make: @Sendable (Set<LiveSource>) throws -> any ClipFile, _ sources: Set<LiveSource>) async throws -> sending any ClipFile {
        nonisolated(unsafe) let file = try make(sources)   // 刚建出来，没有第二处拿着它
        return file
    }

    /// 编码器收不收这么大的画面。直接用在 `LivePlan.refusal` 里：拖框时每动一下、每块屏都要问，所以多数时候不碰编码器。
    public static func takes(_ geometry: LiveGeometry) -> Bool { gate.takes(geometry.width, geometry.height) }
    private static let gate = SizeGate(trial: accepts)
    /// 真建一个编码会话，要几毫秒。
    static func accepts(_ width: Int, _ height: Int) -> Bool {
        var session: VTCompressionSession?
        guard VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264, encoderSpecification: nil,
                                         imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &session) == noErr, let session else { return false }
        defer { VTCompressionSessionInvalidate(session) }
        return VTCompressionSessionPrepareToEncodeFrames(session) == noErr
    }
    /// 暂存盘还能写多少，先让能重建的缓存腾地方。
    @concurrent public static func room(at folder: URL, _ workload: (any Workload)?) async -> Int64? {
        do throws(ActionError) { try await workload?.ensureSpace(reserve, at: folder) } catch {
            if case .failed(.diskFull, _) = error { return 0 }
            return nil
        }
        var folder = folder
        folder.removeAllCachedResourceValues()
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        // 外置盘不支持前一项，报 0，不能当成满了。
        return values?.volumeAvailableCapacityForImportantUsage.flatMap { $0 > 0 ? $0 : nil } ?? values?.volumeAvailableCapacity.map(Int64.init)
    }

    // MARK: 收帧

    public func video(_ frame: LiveFrame) {
        let (isOpen, isFirst) = intake.withLock { state in defer { if state.isOpen { state.isFirst = false } }; return (state.isOpen, state.isFirst) }
        guard isOpen else { return }
        // 约定首帧在主线程上送，那时哪几路真的起来了已经定下。
        if isFirst, Thread.isMainThread { let now = MainActor.assumeIsolated(sources); queue.async { [self] in settle(now) } }
        guard frame.status == .complete, let buffer = frame.buffer else { return queue.async { [self] in still(at: frame.time) } }
        let hold = (try? job.offer(.videoFrames, bytes: buffer.decodedBytes)) ?? nil
        queue.async { [self] in
            guard failure == nil else { return }
            if let hold { accept(Pending(buffer: frame.buffer!, time: after(frame.time), hold: hold, isNew: true)) } else { dropped += 1 }
            judge(isDropped: hold == nil, at: frame.time.seconds)
            tick(frame.time)
        }
    }
    public func audio(_ samples: LiveSamples) {
        let seconds = samples.buffer.duration.seconds
        let backlog = intake.withLock { state -> Double? in
            guard state.isOpen else { return nil }
            state.audioBacklog += seconds
            return state.audioBacklog
        }
        guard let backlog else { return }
        queue.async { [self] in
            intake.withLock { $0.audioBacklog -= seconds }
            if failure == nil, backlog > 2 { fail(.overloaded) }
            if let failure { if failure == .overloaded { lostAudio += seconds }; return }
            mixer?.append(samples.buffer, at: samples.time, from: samples.source)
            still(at: samples.time)
        }
    }

    // MARK: 队列上

    /// 用户选了不录起不来的那几路：没有声音就不该有音轨，所以重开一个文件，此刻还一帧都没写。
    private func settle(_ now: Set<LiveSource>) {
        guard now != opened else { return }
        if now.isEmpty != opened.isEmpty {
            file.cancel()
            do { file = try make(now) } catch { return fail(Self.reason(for: error)) }
        }
        opened = now
        mixer = now.isEmpty ? nil : AudioMixer(now)
    }
    /// 继续后的首帧可能与上一帧同一时刻，错开一点点。
    private func after(_ time: CMTime) -> CMTime {
        lastTime.isValid && time <= lastTime ? lastTime + CMTime(value: 1, timescale: 600) : time
    }
    private func accept(_ frame: Pending) {
        last = frame.buffer; lastTime = frame.time
        pending.append(frame)
    }
    /// 画面不动时系统不给新帧。一秒没有新画面就把上一帧再写一次，否则不会有新的分片，意外退出后恢复出来的会停在最后一次画面变化。
    private func still(at time: CMTime) {
        guard failure == nil else { return }
        if let last, pending.isEmpty, (time - lastTime).seconds >= 1 { accept(Pending(buffer: last, time: time, hold: nil, isNew: false)) }
        tick(time)
    }
    private func tick(_ time: CMTime) {
        let seconds = time.seconds
        if let mixer {
            blocks += mixer.take(upTo: time)
            if opened.contains(.microphone), seconds - levelTime >= 0.1 { levelTime = seconds; tell(.level(mixer.takePeak())) }
        }
        drain()
        if Double(blocks.count * AudioMixer.block) / AudioMixer.rate > 2 { fail(.overloaded) }
        if seconds - checkTime >= 5 { checkTime = seconds; checkRoom(at: seconds) }
    }
    private func drain() {
        while let frame = pending.first, file.takesVideo {
            file.video(frame.buffer, at: frame.time)
            frame.hold?.release()
            pending.removeFirst()
            if frame.isNew { written += 1 }
        }
        while let block = blocks.first, file.takesAudio { file.audio(block); blocks.removeFirst() }
        if let error = file.failure { fail(Self.reason(for: error)) }
    }
    /// 3 秒里丢掉一半以上才算跟不上。画面很少时一两帧说明不了什么。
    private func judge(isDropped: Bool, at time: Double) {
        recent.append((time, isDropped))
        recent.removeAll { $0.time < time - 3 }
        if time >= 3, recent.count >= fps / 3, recent.count(where: \.isDropped) * 2 > recent.count { fail(.overloaded) }
    }
    private func checkRoom(at time: Double) {
        guard !isChecking else { return }
        isChecking = true
        Task.detached(priority: .utility) { [self] in
            let free = await room()
            queue.async { [self] in isChecking = false; if let free { measure(free, at: time) } }
        }
    }
    private func measure(_ free: Int64, at time: Double) {
        guard failure == nil, intake.withLock({ $0.isOpen }) else { return }
        if free < Self.reserve { return fail(.diskFull) }
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        sizes.append((time, bytes))
        while sizes.count > 2, sizes[1].time <= time - 30 { sizes.removeFirst() }
        let speed = Double(bytes - sizes[0].bytes) / (time - sizes[0].time), left = speed > 0 ? Double(free - Self.reserve) / speed / 60 : .infinity
        let now = left < 5 ? max(1, Int(left)) : nil
        if now != minutes { minutes = now; tell(.room(minutes: now)) }
    }
    private func fail(_ failure: Failure) {
        guard self.failure == nil else { return }
        self.failure = failure
        intake.withLock { $0.isOpen = false }
        tell(.failed(failure))
    }
    private func tell(_ event: Event) { DispatchQueue.main.async { [send] in MainActor.assumeIsolated { send(event) } } }   // 主队列保证先后
    private func forget() {
        pending.forEach { $0.hold?.release() }
        pending = []; blocks = []; last = nil
    }

    // MARK: 收尾

    /// 写完剩下的并封装。可以重复调用，得到的是同一次收尾的结果。先停会话再调用。
    /// 一帧都没有时不留文件，抛 `.failed(.capture, …)`。
    public func finish(at elapsed: Duration) async throws(ActionError) -> Summary {
        try await close { [self] in await wrapUp(at: elapsed) }.get()
    }
    /// 不要了，文件一并删掉。已经在收尾的等它做完，文件由片段库删。
    public func cancel() async {
        _ = await close { [self] in
            await withCheckedContinuation { done in queue.async { [self] in forget(); file.cancel(); done.resume() } }
            return .failure(.cancelled)
        }
    }
    private func close(_ body: @escaping @Sendable () async -> Result<Summary, ActionError>) async -> Result<Summary, ActionError> {
        intake.withLock { $0.isOpen = false }
        return await closing.withLock { task in
            if let task { return task }
            let new = Task.detached(priority: .userInitiated) { [job] in defer { job.finish() }; return await body() }
            task = new
            return new
        }.value
    }
    private func onQueue<Value: Sendable>(_ body: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { done in queue.async { done.resume(returning: body()) } }
    }
    private func wrapUp(at elapsed: Duration) async -> Result<Summary, ActionError> {
        let (end, hasFrames) = await onQueue { [self] in
            let end = lastTime.isValid ? max(CMTime(elapsed), lastTime + CMTime(value: 1, timescale: 600)) : .zero
            if file.failure == nil, lastTime.isValid, let mixer { blocks += mixer.finish(at: end) }
            return (end, lastTime.isValid)
        }
        // 编码器慢的话再等一会儿；一直不收就用已经写进去的，少了多少声音记下来。
        let deadline = ContinuousClock.now + patience.drain
        while hasFrames, ContinuousClock.now < deadline {
            if await onQueue({ [self] in if file.failure == nil { drain() }; return file.failure != nil || pending.isEmpty && blocks.isEmpty }) { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        let (written, dropped, lost, failure) = await onQueue { [self] in
            dropped += pending.count(where: \.isNew)
            lostAudio += Double(blocks.count * AudioMixer.block) / AudioMixer.rate
            forget()
            return (written, dropped, file.failure == nil ? Duration.seconds(lostAudio) : .zero, failure)
        }
        guard written > 0 else {
            await onQueue { [self] in file.cancel() }
            return .failure(failure.map(Self.error) ?? .failed(.capture, tr("没有录到画面")))
        }
        let isWhole = await seal(at: end)
        if isWhole == nil { detach() }
        return .success(Summary(isWhole: isWhole ?? false, elapsed: Duration(end), written: written, dropped: dropped, lostAudio: lost))
    }
    /// 等过了头返回 nil，封装留在后台自己了结。
    private func seal(at end: CMTime) async -> Bool? {
        let (answers, answer) = AsyncStream<Bool?>.makeStream()
        Task.detached(priority: .userInitiated) { [self] in answer.yield(await file.finish(at: end)) }
        let timer = Task.detached { [patience] in try? await Task.sleep(for: patience.seal); answer.yield(nil) }
        defer { timer.cancel() }
        for await first in answers { return first }
        return nil
    }
    /// 分片的文件随时能播，换成它此刻的一份：封装晚些时候万一又动起来，改的是原来那份，不会在播放、导出时变掉。做不成就还用原来的。
    private func detach() {
        let copy = url.deletingLastPathComponent().appending(path: "copy.\(url.pathExtension)"), files = FileManager.default
        if (try? files.copyItem(at: url, to: copy)) == nil || rename(copy.path, url.path) != 0 { try? files.removeItem(at: copy) }
    }

    // MARK: 出错

    static func reason(for error: any Error) -> Failure {
        var next: NSError? = error as NSError
        while let error = next {
            switch (error.domain, error.code) {
            case (AVFoundationErrorDomain, AVError.diskFull.rawValue), (NSCocoaErrorDomain, CocoaError.fileWriteOutOfSpace.rawValue), (NSPOSIXErrorDomain, Int(ENOSPC)), (NSOSStatusErrorDomain, -34): return .diskFull
            default: next = error.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        return .broken
    }
    private static func error(_ failure: Failure) -> ActionError {
        switch failure {
        case .overloaded: .failed(.capture, tr("处理不过来"))
        case .diskFull: .failed(.diskFull, tr("磁盘已满"))
        case .broken: .failed(.capture, tr("录制出错"))
        }
    }
    static func explain(_ error: any Error) -> ActionError { Self.error(reason(for: error)) }
    /// 测试据此按内容的速度喂，不必等真实时间。
    func settled() async { while await !onQueue({ [self] in drain(); return pending.isEmpty && blocks.isEmpty || failure != nil }) { try? await Task.sleep(for: .milliseconds(1)) } }
}

extension CMTime {
    init(_ duration: Duration) {
        let (seconds, attoseconds) = duration.components
        self.init(value: seconds * 1_000_000_000 + attoseconds / 1_000_000_000, timescale: 1_000_000_000)
    }
}
extension Duration { init(_ time: CMTime) { self = .nanoseconds(time.convertScale(1_000_000_000, method: .default).value) } }

/// 先做便宜的判断，只有特别大或特别小的才去试编码器，并记住上一次的答案：同一个大小会被接连问好几遍。
final class SizeGate: Sendable {
    /// H.264 编码器都收的大小。
    static let widths = 16...4096, heights = 16...2304
    private let last = Mutex<(width: Int, height: Int, isTaken: Bool)?>(nil), trial: @Sendable (Int, Int) -> Bool
    init(trial: @escaping @Sendable (Int, Int) -> Bool) { self.trial = trial }
    func takes(_ width: Int, _ height: Int) -> Bool {
        guard WorkLane.videoFrames.fits(width * height * 3 / 2) else { return false }
        if Self.widths.contains(width), Self.heights.contains(height) { return true }
        if let last = last.withLock({ $0 }), last.width == width, last.height == height { return last.isTaken }
        let isTaken = trial(width, height)
        last.withLock { $0 = (width, height, isTaken) }
        return isTaken
    }
}
