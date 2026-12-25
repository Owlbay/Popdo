import Accelerate
import Contracts
import CoreGraphics
import Words

/// 整张底图按格子取平均后的小图：一格一个像素。画的时候按格子放大、不做插值，就是马赛克。
struct Pixelation: Hashable, Sendable {
    var block: Int
    /// 只有看得见的像素参与平均。被裁掉或被遮挡的像素若算进去，会从跨在边界上的格子里漏出来。
    var visible: CGRect
    var hidden: [CGRect]

    /// 画出这份文档需要的小图，每种格子大小一张。
    static func needed(for document: Document, size: CGSize) -> [Pixelation] {
        let mosaics = document.marks.filter { $0.layer == .mosaic }
        let redactions: [CGRect] = mosaics.isEmpty ? [] : document.marks.compactMap { if case .redaction(let rect) = $0.shape { rect.integral } else { nil } }
        return Set(mosaics.compactMap(\.block)).sorted().map { block in
            // 格子会伸出马赛克边界，最多一格。
            let reach = mosaics.filter { $0.block == block }.map { $0.bounds.insetBy(dx: -CGFloat(block), dy: -CGFloat(block)) }
            return Pixelation(block: block, visible: document.crop ?? CGRect(origin: .zero, size: size),
                              hidden: redactions.filter { redaction in reach.contains { $0.intersects(redaction) } })
        }
    }

    /// 在后台调用。逐行带处理，不另开一份整图大小的内存；Task 取消时中途停下。
    func render(_ base: ImageRef, owner: Owner) throws(ActionError) -> ImageRef {
        let image = try base.cgImage(), wide = image.colorSpace?.isWideGamutRGB ?? false
        let width = base.width, height = base.height, block = block
        return try ImageRef(width: (width + block - 1) / block, height: (height + block - 1) / block, scale: 1, wideGamut: wide, owner: owner) { output in
            guard let space = output.colorSpace, let target = output.data,
                  let band = CGContext(data: nil, width: width, height: block, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let source = band.data
            else { throw ActionError.failed(.image, tr("内存不足，无法生成马赛克")) }
            band.translateBy(x: 0, y: CGFloat(block)); band.scaleBy(x: 1, y: -1)
            band.interpolationQuality = .none
            var row = [Float](repeating: 0, count: width), sums = [[Float]](repeating: row, count: 4)

            for index in 0..<output.height {
                try Task.checkCancellation()
                let top = CGFloat(index * block)
                band.clear(CGRect(x: 0, y: 0, width: width, height: block))
                band.saveGState()
                band.translateBy(x: 0, y: -top)
                band.clip(to: visible)
                band.drawTopLeft(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                band.restoreGState()
                for rect in hidden { band.clear(rect.offsetBy(dx: 0, dy: -top)) }

                let rows = min(block, height - index * block), out = target.advanced(by: index * output.bytesPerRow).assumingMemoryBound(to: UInt8.self)
                for channel in 0..<4 {
                    vDSP_vclr(&sums[channel], 1, vDSP_Length(width))
                    for line in 0..<rows {
                        let start = source.advanced(by: line * band.bytesPerRow + channel).assumingMemoryBound(to: UInt8.self)
                        vDSP_vfltu8(start, 4, &row, 1, vDSP_Length(width))
                        vDSP_vadd(sums[channel], 1, row, 1, &sums[channel], 1, vDSP_Length(width))
                    }
                }
                for column in 0..<output.width {
                    let first = column * block, count = min(block, width - first)
                    func sum(_ channel: Int) -> Float {
                        var total: Float = 0
                        sums[channel].withUnsafeBufferPointer { vDSP_sve($0.baseAddress! + first, 1, &total, vDSP_Length(count)) }
                        return total
                    }
                    // 除以不透明度之和而不是像素数：看不见的像素既不算颜色，也不占分母。
                    let alpha = sum(3)
                    for channel in 0..<3 { out[column * 4 + channel] = alpha > 0 ? UInt8(min(255, (sum(channel) / alpha * 255).rounded())) : 0 }
                    out[column * 4 + 3] = alpha > 0 ? 255 : 0
                }
            }
        }
    }
}
