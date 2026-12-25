import CoreServices
import Foundation
import SearchCommon

/// 事件只当「这个目录该重看了」，不当操作记录：整个目录移走时子项没有事件，离线期间的也可能只报旧路径。
struct FeedEvent: Sendable, Equatable {
    /// 相对卷根，不带开头的斜杠。
    var path: String
    var isFolder: Bool
    /// 系统丢了细节，要连同里面全部重看。
    var isDeep = false
    /// 监听的那个目录自己被改名、移走或换掉了。
    var isRootChange = false
}
struct FeedBatch: Sendable {
    var events: [FeedEvent]
    /// 这一批里最后一个事件号。存下它，下次从这里接着听。
    var last: UInt64
}
/// 能不能从上次的事件号接着听。
struct FeedPosition: Sendable, Equatable {
    /// 卷上那份事件记录的编号；换了就接不上。nil：这个卷不留记录。
    var history: String?
    var current: UInt64
}

protocol ChangeFeed: Sendable {
    func position(of volume: Volume) -> FeedPosition
    /// 调用时就开始听；不再读这个流就停止。
    /// - Parameter last: 从哪个事件号之后补起；nil 从现在开始。
    func watch(_ relative: String, on volume: Volume, after last: UInt64?) -> AsyncStream<FeedBatch>
}

struct SystemChangeFeed: ChangeFeed {
    func position(of volume: Volume) -> FeedPosition {
        FeedPosition(history: FSEventsCopyUUIDForDevice(volume.device).map { CFUUIDCreateString(nil, $0) as String }, current: FSEventsGetCurrentEventId())
    }
    func watch(_ relative: String, on volume: Volume, after last: UInt64?) -> AsyncStream<FeedBatch> {
        AsyncStream { continuation in
            var context = FSEventStreamContext(version: 0, info: Unmanaged.passRetained(Receiver(continuation)).toOpaque(), retain: nil,
                                               release: { Unmanaged<Receiver>.fromOpaque($0!).release() }, copyDescription: nil)
            let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot
            let callback: FSEventStreamCallback = { _, info, count, paths, flags, ids in
                let paths = unsafeBitCast(paths, to: CFArray.self) as? [String] ?? []
                Unmanaged<Receiver>.fromOpaque(info!).takeUnretainedValue().receive(paths, UnsafeBufferPointer(start: flags, count: count), UnsafeBufferPointer(start: ids, count: count))
            }
            guard let stream = FSEventStreamCreateRelativeToDevice(nil, callback, &context, volume.device, [relative] as CFArray, last ?? FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                                                   0.5, FSEventStreamCreateFlags(flags)) else { return continuation.finish() }
            let queue = DispatchQueue(label: "search.index.events", qos: .utility), running = Running(stream)
            FSEventStreamSetDispatchQueue(stream, queue)
            FSEventStreamStart(stream)
            continuation.onTermination = { _ in queue.async { running.stop() } }
        }
    }
    private final class Running: @unchecked Sendable {
        let stream: FSEventStreamRef
        init(_ stream: FSEventStreamRef) { self.stream = stream }
        func stop() { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
    }
    private final class Receiver: Sendable {
        let continuation: AsyncStream<FeedBatch>.Continuation
        init(_ continuation: AsyncStream<FeedBatch>.Continuation) { self.continuation = continuation }
        func receive(_ paths: [String], _ flags: UnsafeBufferPointer<FSEventStreamEventFlags>, _ ids: UnsafeBufferPointer<FSEventStreamEventId>) {
            var batch = FeedBatch(events: [], last: 0)
            for (index, path) in paths.enumerated() {
                func has(_ flag: Int) -> Bool { flags[index] & FSEventStreamEventFlags(flag) != 0 }
                // 目录自己变了的那条不带事件号。
                if !has(kFSEventStreamEventFlagRootChanged) { batch.last = max(batch.last, ids[index]) }
                if has(kFSEventStreamEventFlagHistoryDone) { continue }
                batch.events.append(FeedEvent(path: path.split(separator: "/").joined(separator: "/"), isFolder: has(kFSEventStreamEventFlagItemIsDir),
                                              isDeep: has(kFSEventStreamEventFlagMustScanSubDirs) || has(kFSEventStreamEventFlagEventIdsWrapped), isRootChange: has(kFSEventStreamEventFlagRootChanged)))
            }
            continuation.yield(batch)
        }
    }
}
