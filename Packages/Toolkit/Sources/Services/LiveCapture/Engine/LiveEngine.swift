import Contracts
import CoreMedia
import CoreVideo

/// 采集引擎。只管把一个目标的画面与声音送出来，不懂会话、暂停与时间轴。测试在这里换成按脚本送帧的替身。
protocol LiveEngine: Sendable {
    /// 建流并开始。帧与样本在引擎自己的串行队列上送给 `output`；流被系统停掉时调用一次 `stopped`，之后不再送。
    func start(_ target: ScreenTarget, _ config: EngineConfig, output: any EngineOutput) async throws(EngineFailure) -> any EngineStream
}
protocol EngineStream: Sendable {
    /// 返回时画面与声音都已停。已经被系统停掉的也可以再停。
    func stop() async
}
struct EngineConfig: Sendable, Equatable {
    var width: Int, height: Int
    /// 采集范围，单位是点，以目标自己的左上角为原点；nil 即整个目标。
    var source: CGRect?
    var fps: Int, pixelFormat: LiveFrameSpec.PixelFormat, showsCursor: Bool
    var recordsSystemAudio = false
    /// 麦克风的设备编号；nil 即不收音。
    var microphone: String?
}
protocol EngineOutput: AnyObject, Sendable {
    func frame(_ frame: EngineFrame)
    func samples(_ samples: EngineSamples)
    func stopped(_ failure: EngineFailure)
}
/// 时间是宿主时钟。像素只读，所以可以跨线程交出去。
struct EngineFrame: @unchecked Sendable {
    var buffer: CVPixelBuffer?
    var time: CMTime
    var status: LiveFrame.Status
    var shape: Shape
    /// 内容此刻的样子，用来判断取景是否变了。
    struct Shape: Sendable, Equatable {
        /// 单位是点。
        var content: CGRect
        /// 放进缓冲时缩了多少。窗口拖大以后系统会把它缩小塞进来。
        var scale: CGFloat
        /// 窗口挪位置不算变，所以只比大小。
        func matches(_ other: Shape) -> Bool {
            abs(content.width - other.content.width) < 0.5 && abs(content.height - other.content.height) < 0.5 && abs(scale - other.scale) < 0.001
        }
    }
}
struct EngineSamples: @unchecked Sendable {
    var buffer: CMSampleBuffer
    var time: CMTime
    var source: LiveSource
}
enum EngineFailure: Error, Sendable, Equatable {
    /// 没有录屏权限，或被收回。
    case permission
    /// 目标已经不在。
    case targetGone
    case systemAudio, microphone
    /// 用户在系统的录屏指示里点了停止。
    case stoppedByUser
    /// 错误码，只供说明。
    case other(Int)
}
