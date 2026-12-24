import AVFoundation
import Contracts
import CoreMedia
import ScreenCaptureKit
import Synchronization

/// ScreenCaptureKit 实现，本目标里只有这个文件导入它。画面、系统声音、麦克风都从同一个流出，时间戳同源。
struct SystemLiveEngine: LiveEngine {
    func start(_ target: ScreenTarget, _ config: EngineConfig, output: any EngineOutput) async throws(EngineFailure) -> any EngineStream {
        do {
            let stream = Running(output)
            try await stream.begin(try await Self.filter(for: target), config)
            return stream
        } catch let failure as EngineFailure { throw failure } catch { throw Self.map(error) }
    }

    private static func filter(for target: ScreenTarget) async throws -> SCContentFilter {
        // 本应用的窗口此刻可能一扇都不在屏幕上，仍要从名单里找到自己，所以不限在屏的。
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        switch target {
        case .window(let wanted):
            guard let window = content.windows.first(where: { $0.windowID == wanted.number && $0.owningApplication?.processID == wanted.processID }) else { throw EngineFailure.targetGone }
            return SCContentFilter(desktopIndependentWindow: window)
        case .display(let wanted), .region(_, let wanted):
            guard let display = content.displays.first(where: { $0.displayID == wanted.id }) else { throw EngineFailure.targetGone }
            let own = ProcessInfo.processInfo.processIdentifier
            // 贴图、控制条、黄框、预览都不进画面。
            return SCContentFilter(display: display, excludingApplications: content.applications.filter { $0.processID == own }, exceptingWindows: [])
        }
    }
    static func configuration(_ config: EngineConfig) -> SCStreamConfiguration {
        let out = SCStreamConfiguration()
        out.width = config.width; out.height = config.height
        if let source = config.source { out.sourceRect = source }
        out.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(config.fps))
        out.pixelFormat = config.pixelFormat == .bgra ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        out.queueDepth = 5
        out.showsCursor = config.showsCursor
        out.scalesToFit = false
        out.ignoreShadowsSingleWindow = true   // 输出尺寸按窗口本身算，带上阴影会被压缩进去
        out.ignoreGlobalClipSingleWindow = true   // 窗口伸出屏幕的部分照样录，尺寸才不会随位置变
        out.capturesAudio = config.recordsSystemAudio
        out.excludesCurrentProcessAudio = true
        out.sampleRate = 48_000; out.channelCount = 2
        out.captureMicrophone = config.microphone != nil
        out.microphoneCaptureDeviceID = config.microphone
        return out
    }
    static func map(_ error: any Error) -> EngineFailure {
        guard let error = error as? SCStreamError else { return .other((error as NSError).code) }
        return switch error.code {
        case .userDeclined: .permission   // 「系统停了流」不在这里：头文件没说是撤权，由会话再问一次权限
        case .userStopped: .stoppedByUser
        case .failedToStartAudioCapture: .systemAudio
        case .failedToStartMicrophoneCapture: .microphone
        case .noCaptureSource, .noWindowList, .noDisplayList: .targetGone
        default: .other(error.errorCode)
        }
    }

    /// 一个开着的流。可变的两样都在锁里，`SCStream` 只在 `begin` 里写一次。
    private final class Running: NSObject, EngineStream, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
        private let output: any EngineOutput, queue = DispatchQueue(label: "local.mactoolkit.live", qos: .userInteractive)
        private var stream: SCStream?
        private let isOver = Mutex(false), unplugged = Mutex<Token?>(nil)
        init(_ output: any EngineOutput) { self.output = output }

        func begin(_ filter: SCContentFilter, _ config: EngineConfig) async throws {
            let stream = SCStream(filter: filter, configuration: SystemLiveEngine.configuration(config), delegate: self)
            self.stream = stream
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            if config.recordsSystemAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
            if let microphone = config.microphone {
                try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
                let token = NotificationCenter.default.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: nil) { [weak self] note in
                    if (note.object as? AVCaptureDevice)?.uniqueID == microphone { self?.over(.microphone) }
                }
                let wrapped = Token(value: token)
                unplugged.withLock { $0 = wrapped }
            }
            do { try await stream.startCapture() } catch { unwatch(); throw error }
        }
        func stop() async {
            unwatch()
            _ = isOver.withLock { over in defer { over = true }; return over }
            try? await stream?.stopCapture()   // 已被系统停掉时报错，目的已经达到
        }
        /// 通知中心的凭据只用来退订，任意线程都行。
        private struct Token: @unchecked Sendable { let value: any NSObjectProtocol }
        private func unwatch() { if let token = unplugged.withLock({ token in defer { token = nil }; return token }) { NotificationCenter.default.removeObserver(token.value) } }
        private func over(_ failure: EngineFailure) {
            if isOver.withLock({ over in defer { over = true }; return over }) { return }
            unwatch()
            output.stopped(failure)
        }

        func stream(_ stream: SCStream, didStopWithError error: any Error) { over(SystemLiveEngine.map(error)) }
        func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
            guard buffer.isValid else { return }
            switch type {
            case .screen: if let frame = SystemLiveEngine.frame(buffer) { output.frame(frame) }
            case .audio: output.samples(EngineSamples(buffer: buffer, time: buffer.presentationTimeStamp, source: .system))
            case .microphone: output.samples(EngineSamples(buffer: buffer, time: buffer.presentationTimeStamp, source: .microphone))
            @unknown default: break
            }
        }
    }
    /// 只认完整帧与「没有变化」；开始、挂起、空白都不送。
    static func frame(_ buffer: CMSampleBuffer) -> EngineFrame? {
        guard let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let status = (info[.status] as? Int).flatMap(SCFrameStatus.init(rawValue:)) else { return nil }
        let content = (info[.contentRect] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .zero
        let shape = EngineFrame.Shape(content: content, scale: info[.contentScale] as? CGFloat ?? 1)
        switch status {
        case .complete:
            guard let pixels = buffer.imageBuffer else { return nil }
            return EngineFrame(buffer: pixels, time: buffer.presentationTimeStamp, status: .complete, shape: shape)
        case .idle: return EngineFrame(buffer: nil, time: buffer.presentationTimeStamp, status: .idle, shape: shape)
        default: return nil
        }
    }
}
