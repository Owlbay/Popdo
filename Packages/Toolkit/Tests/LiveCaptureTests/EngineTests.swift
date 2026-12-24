import CoreMedia
import CoreVideo
import Foundation
@testable import LiveCapture
import ScreenCaptureKit
import Testing
import ToolkitTestSupport

/// 只测换算：不建流、不列屏幕上的内容，所以不需要权限。
@Suite struct 引擎换算 {
    @Test func 配置照要求给出() {
        let video = SystemLiveEngine.configuration(EngineConfig(width: 120, height: 80, source: CGRect(x: 1, y: 2, width: 60, height: 40), fps: 30, pixelFormat: .video420, showsCursor: true,
                                                                recordsSystemAudio: true, microphone: "mic"))
        #expect(video.width == 120 && video.height == 80 && video.sourceRect == CGRect(x: 1, y: 2, width: 60, height: 40) && video.minimumFrameInterval == CMTime(value: 1, timescale: 30))
        #expect(video.pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange && video.capturesAudio && video.excludesCurrentProcessAudio)
        #expect(video.captureMicrophone && video.microphoneCaptureDeviceID == "mic" && video.ignoreShadowsSingleWindow && video.sampleRate == 48_000)
        let silent = SystemLiveEngine.configuration(EngineConfig(width: 2, height: 2, fps: 60, pixelFormat: .bgra, showsCursor: false))
        #expect(!silent.capturesAudio && !silent.captureMicrophone && silent.microphoneCaptureDeviceID == nil && !silent.showsCursor && silent.pixelFormat == kCVPixelFormatType_32BGRA)
    }
    @Test(arguments: [(SCStreamError.Code.userDeclined, EngineFailure.permission), (.systemStoppedStream, .other(-3821)), (.userStopped, .stoppedByUser), (.failedToStartAudioCapture, .systemAudio),
                      (.failedToStartMicrophoneCapture, .microphone), (.noCaptureSource, .targetGone), (.internalError, .other(SCStreamError.Code.internalError.rawValue))])
    func 错误码(_ code: SCStreamError.Code, _ failure: EngineFailure) {
        #expect(SystemLiveEngine.map(NSError(domain: SCStreamErrorDomain, code: code.rawValue)) == failure)
        #expect(SystemLiveEngine.map(NSError(domain: "别处", code: 7)) == .other(7))
    }
    @Test func 只认完整帧与没有变化() throws {
        func sample(_ status: SCFrameStatus) throws -> CMSampleBuffer {
            let pixels = FakeLiveSession.pixels(width: 8, height: 4)
            var format: CMVideoFormatDescription?, out: CMSampleBuffer?
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels, formatDescriptionOut: &format)
            var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: 5, timescale: 1), decodeTimeStamp: .invalid)
            CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixels, formatDescription: try #require(format), sampleTiming: &timing, sampleBufferOut: &out)
            let buffer = try #require(out), info = try #require(CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: true) as? [NSMutableDictionary])[0]
            info[SCStreamFrameInfo.status.rawValue] = status.rawValue
            info[SCStreamFrameInfo.contentRect.rawValue] = CGRect(x: 0, y: 0, width: 4, height: 2).dictionaryRepresentation
            info[SCStreamFrameInfo.contentScale.rawValue] = 0.5
            return buffer
        }
        let whole = try #require(SystemLiveEngine.frame(try sample(.complete)))
        #expect(whole.buffer != nil && whole.time.seconds == 5 && whole.shape == .init(content: CGRect(x: 0, y: 0, width: 4, height: 2), scale: 0.5))
        let idle = try #require(SystemLiveEngine.frame(try sample(.idle)))
        #expect(idle.status == .idle && idle.buffer == nil)
        for status in [SCFrameStatus.started, .suspended, .blank, .stopped] { #expect(SystemLiveEngine.frame(try sample(status)) == nil) }
    }
}
