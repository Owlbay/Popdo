import CoreGraphics

/// 屏幕位置，与图像分开传递，绝不含像素。使用前必须复核仍然有效，失效就结束，不换目标。
public enum ScreenTarget: Sendable, Hashable {
    /// 系统会复用显示器编号，因此同时核对 uuid 与像素尺寸。
    public struct Display: Sendable, Hashable {
        public var id: CGDirectDisplayID, uuid: String
        public var pixelWidth: Int, pixelHeight: Int, scale: CGFloat
        public init(id: CGDirectDisplayID, uuid: String, pixelWidth: Int, pixelHeight: Int, scale: CGFloat) {
            self.id = id; self.uuid = uuid
            self.pixelWidth = pixelWidth; self.pixelHeight = pixelHeight; self.scale = scale
        }
    }
    /// 窗口编号可能被复用，因此同时核对所属进程。
    public struct Window: Sendable, Hashable {
        public var number: CGWindowID, processID: Int32
        public init(number: CGWindowID, processID: Int32) { self.number = number; self.processID = processID }
    }
    case display(Display)
    case window(Window)
    /// 该屏像素坐标，左上角为原点，边缘已取整。
    case region(CGRect, on: Display)
}
