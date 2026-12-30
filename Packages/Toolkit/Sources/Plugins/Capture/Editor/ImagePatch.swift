import Contracts
import CoreImage
import Vision
import Words

extension Tool {
    var filterHint: String {
        switch self {
        case .cutout: tr("框选主体，移除框内背景")
        default: tr("框选要模糊的区域，敏感信息请用遮挡")
        }
    }
}

/// 撤销栈只共享处理过的那块像素。最后一份文档放手时归还占用。
final class ImagePatch: Sendable, Equatable {
    let rect: CGRect, image: ImageRef
    private init(_ rect: CGRect, _ image: ImageRef) { self.rect = rect; self.image = image }
    deinit { image.release() }
    static func == (lhs: ImagePatch, rhs: ImagePatch) -> Bool { lhs === rhs }

    static func make(_ tool: Tool, in rect: CGRect, document: Document, base: ImageRef, owner: Owner) throws -> ImagePatch {
        // 不读取裁掉的部分。既有遮挡和马赛克先合成，以免取样把框内的颜色带到框外。
        var source = document
        source.marks.removeAll { $0.layer == .ink }
        source.watermark = nil
        source.crop = rect
        let input = try Composer.make(source, base: base, owner: owner)
        defer { input.release() }
        let raw = try input.cgImage()
        try Task.checkCancellation()
        let output: ImageRef
        switch tool {
        case .blur, .cutout:
            let input = CIImage(cgImage: raw)
            let result: CIImage
            if tool == .cutout {
                let request = VNGenerateForegroundInstanceMaskRequest()
                let handler = VNImageRequestHandler(cgImage: raw)
                try handler.perform([request])
                guard let mask = request.results?.first, !mask.allInstances.isEmpty else {
                    throw ActionError.failed(.image, tr("没有找到主体，请重新框选"))
                }
                let pixels = try mask.generateMaskedImage(ofInstances: mask.allInstances, from: handler, croppedToInstancesExtent: false)
                result = CIImage(cvPixelBuffer: pixels)
            } else {
                result = input.clampedToExtent().applyingGaussianBlur(sigma: 6 * base.scale)
            }
            guard let image = CIContext().createCGImage(result, from: input.extent, format: .RGBA8, colorSpace: raw.colorSpace) else {
                throw ActionError.failed(.image, tr("图像合成失败"))
            }
            output = try ImageRef(copying: image, scale: base.scale, owner: owner)
        default: throw ActionError.notAccepted
        }
        return ImagePatch(rect, output)
    }
}
