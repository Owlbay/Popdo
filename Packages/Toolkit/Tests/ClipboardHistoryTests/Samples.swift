import AppKit
import Foundation
import Synchronization
import ToolkitTestSupport

/// 测试用的小图。
enum Sample {
    static func png(_ width: Int = 40, _ height: Int = 20, shade: CGFloat = 0) -> Data { encode(width, height, shade, .png) }
    static func tiff(_ width: Int = 40, _ height: Int = 20, shade: CGFloat = 0) -> Data { encode(width, height, shade, .tiff) }
    private static func encode(_ width: Int, _ height: Int, _ shade: CGFloat, _ type: NSBitmapImageRep.FileType) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(TestImage.make(width: width, height: height), in: CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(gray: shade, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 2))
        return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: type, properties: [:])!
    }
}

/// 让入库停在提交前。阻塞的是存储自己那条线程，主线程照常走。
final class Stop: Sendable {
    private let semaphore = DispatchSemaphore(value: 0), arrivals = Mutex(0)
    var count: Int { arrivals.withLock { $0 } }
    var hasArrived: Bool { count > 0 }
    func wait() { arrivals.withLock { $0 += 1 }; semaphore.wait() }
    func open() { semaphore.signal() }
}
