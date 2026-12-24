@preconcurrency import AVFoundation
import Contracts

enum CaptureFailure: Error { case noDevice, failed }

/// 收音。每次听写新建一个，用完即弃。样本一律 16 kHz、单声道、16 位。
@MainActor protocol AudioCapture: AnyObject {
    /// - Parameters:
    ///   - device: 用户指定的麦克风；nil 用系统默认的。指定的不在时抛 `.noDevice`，不改用另一个（SES-03）。
    ///   - samples: 在采集队列上调用。
    ///   - lost: 设备断开、采集出错。
    func start(device: String?, samples: @escaping @Sendable ([Int16]) -> Void, lost: @escaping @Sendable () -> Void) async throws(CaptureFailure)
    /// 返回之后不再有任何回调，系统的收音指示随之熄灭。可重复调用。
    func stop() async
}

/// 用 `AVCaptureSession` 而不是 `AVAudioEngine`：换设备干净，断开有现成通知，能直接要指定的格式。
final class SystemAudioCapture: AudioCapture {
    /// 会话的配置、启停和样本回调都在这一条队列上，所以 `stop()` 排在它后面做完，就不会再有回调。
    private final class Recorder: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
        let queue = DispatchQueue(label: "speech.dictation.capture")
        private var session: AVCaptureSession?, output: AVCaptureAudioDataOutput?, watches: [any NSObjectProtocol] = []
        private var samples: (@Sendable ([Int16]) -> Void)?

        func start(_ device: AVCaptureDevice, _ samples: @escaping @Sendable ([Int16]) -> Void, _ lost: @escaping @Sendable () -> Void) -> Bool {
            let session = AVCaptureSession(), output = AVCaptureAudioDataOutput()
            guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input), session.canAddOutput(output) else { return false }
            session.addInput(input)
            session.addOutput(output)
            output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: AudioFormat.rate, AVNumberOfChannelsKey: 1,
                                    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
            output.setSampleBufferDelegate(self, queue: queue)
            self.session = session; self.output = output; self.samples = samples
            let center = NotificationCenter.default
            watches = [center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil) { _ in lost() },
                       center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { _ in lost() }]
            session.startRunning()
            return session.isRunning
        }
        func stop() {
            watches.forEach(NotificationCenter.default.removeObserver)
            watches = []
            output?.setSampleBufferDelegate(nil, queue: nil)
            session?.stopRunning()
            session = nil; output = nil; samples = nil
        }
        func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
            guard let samples, let block = CMSampleBufferGetDataBuffer(buffer) else { return }
            let count = CMBlockBufferGetDataLength(block) / 2
            guard count > 0 else { return }
            samples([Int16](unsafeUninitializedCapacity: count) { space, used in
                used = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * 2, destination: space.baseAddress!) == noErr ? count : 0
            })
        }
    }
    private enum AudioFormat { static let rate = 16_000.0 }
    private let recorder = Recorder()

    func start(device: String?, samples: @escaping @Sendable ([Int16]) -> Void, lost: @escaping @Sendable () -> Void) async throws(CaptureFailure) {
        guard let device = device.map({ AVCaptureDevice(uniqueID: $0) }) ?? AVCaptureDevice.default(for: .audio) else { throw .noDevice }
        let isRunning = await withCheckedContinuation { done in
            recorder.queue.async { [recorder] in done.resume(returning: recorder.start(device, samples, lost)) }
        }
        if !isRunning { throw .failed }
    }
    func stop() async {
        await withCheckedContinuation { done in recorder.queue.async { [recorder] in recorder.stop(); done.resume() } }
    }
}
