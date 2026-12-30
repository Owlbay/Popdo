import Contracts
import CoreGraphics
import Foundation
import OCRCommon
@preconcurrency import Vision
import Words

/// 系统自带的识别，只在本机算。全应用只用这一种配置：每换一种，系统第一次要花十几秒准备。
struct VisionEngine: OcrEngine {
    static let info = OcrEngineInfo(id: .system, title: Wording.system, symbol: "display", isOnDevice: true, needsConfirmation: false, givesLines: true)
    var info: OcrEngineInfo { Self.info }
    /// 没有调度服务时照样按 `WorkLane.textRecognition` 的块数来。
    let workload: (any Workload)?
    /// 认一块，返回整张图的像素坐标。测试换成慢的，用来核对同时有几块。
    var read: @Sendable (CGImage, Tile) async throws -> [TileLine] = VisionEngine.read
    /// 找二维码，位置同样是整张图的像素。
    var readCodes: @Sendable (CGImage, CGRect) async throws -> [OcrLine] = VisionEngine.readCodes

    func recognize(_ image: ImageRef, region: CGRect?, following version: ContentVersion,
                   progress: @escaping @Sendable (Int, Int) -> Void) async throws(OcrFailure) -> Recognition {
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height), area = (region ?? full).integral.intersection(full)
        guard !area.isEmpty else { throw .failed }
        let tiles = Tile.grid(over: area, scale: image.scale)
        do {
            let (lines, isCut) = Stitcher.join(Array(zip(tiles, try await recognize(image, tiles, progress))))
            // 二维码认不成不该连累文字；真取消了由下面那句报。
            let part = try image.cgImage().cropping(to: area), found = if let part { (try? await readCodes(part, area)) ?? [] } else { [OcrLine]() }
            try Task.checkCancellation()
            // 码里的黑白块有时被当成字，码的内容排在文字后面。
            let (sorted, order) = Layout.arrange(lines.filter { line in !found.contains { code in line.frame.map { code.frame?.contains(CGPoint(x: $0.midX, y: $0.midY)) == true } == true } })
            return Recognition(lines: (sorted + found).enumerated().map { OcrLine(id: $0, $1.text, confidence: $1.confidence, frame: $1.frame, isCode: $1.isCode) },
                               order: isCut && order == .certain ? .uncertain(.seam) : order,
                               engine: .system, engineVersion: "vision.\(Self.request.revision)", isOnDevice: true, region: region)
        } catch {
            // 取消时系统抛的是它自己的错误。
            if Task.isCancelled { throw .cancelled }
            switch error {
            case ActionError.stale: throw .stale
            case ActionError.cancelled, ActionError.disabled, is CancellationError: throw .cancelled
            default: throw .failed
            }
        }
    }
    private func recognize(_ image: ImageRef, _ tiles: [Tile], _ progress: @escaping @Sendable (Int, Int) -> Void) async throws -> [[TileLine]] {
        progress(0, tiles.count)
        let job = try await workload?.begin(tr("识别文字"), .foreground)
        defer { job?.finish() }
        return try await withThrowingTaskGroup(of: (Int, [TileLine]).self) { [read] group in
            var results = Array(repeating: [TileLine](), count: tiles.count), next = 0, done = 0
            func add() {
                guard next < tiles.count else { return }
                let index = next, tile = tiles[next]
                next += 1
                group.addTask {
                    let hold = try await job?.take(.textRecognition, bytes: Int(tile.frame.width * tile.frame.height) * 4)
                    defer { hold?.release() }
                    try Task.checkCancellation()
                    // 整张图当场取、当场切。来源改过时图已释放，剩下的块到这里就停。
                    guard let part = try image.cgImage().cropping(to: tile.frame) else { throw OcrFailure.failed }
                    return (index, try await read(part, tile))
                }
            }
            for _ in 0..<WorkLane.textRecognition.maxItems { add() }
            while let (index, lines) = try await group.next() {
                results[index] = lines
                done += 1
                progress(done, tiles.count)
                add()
            }
            try Task.checkCancellation()
            return results
        }
    }

    // MARK: 系统接口

    /// 只认二维的几种。商品条码下面本来就印着数字，不用再读一遍。
    private static func readCodes(_ image: CGImage, _ area: CGRect) async throws -> [OcrLine] {
        var request = DetectBarcodesRequest()
        request.symbologies = [.qr, .microQR, .aztec, .dataMatrix, .pdf417]
        let size = CGSize(width: image.width, height: image.height)
        return try await request.perform(on: image).compactMap { code in
            guard let text = code.payloadString, !text.isEmpty else { return nil }
            return OcrLine(id: 0, text, confidence: Double(code.confidence), frame: code.boundingBox.toImageCoordinates(size, origin: .upperLeft).offsetBy(dx: area.minX, dy: area.minY), isCode: true)
        }.sorted { ($0.frame!.midY, $0.frame!.midX) < ($1.frame!.midY, $1.frame!.midX) }
    }
    private static var request: RecognizeTextRequest {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        // 逐行选语言模型：英文行不会被中文模型读坏。
        request.automaticallyDetectsLanguage = true
        request.recognitionLanguages = [Locale.Language(identifier: "zh-Hans"), Locale.Language(identifier: "en-US")]
        // 样本上关掉它，高分的编号里认错的反而从 4% 升到 11%：拿不准时它会压低评分。
        request.usesLanguageCorrection = true
        return request
    }
    // 给紧贴上下边缘的单行选区补背景。只用选区内的像素，不扩大实际截图范围。
    private static func input(_ image: CGImage) -> (image: CGImage, inset: Int) {
        guard image.height <= 64 else { return (image, 0) }
        let inset = 10, width = image.width + inset * 2, height = image.height + inset * 2
        guard let sample = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let pixel = sample.data,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (image, 0) }
        sample.interpolationQuality = .high
        sample.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        context.setFillColor(gray: pixel.load(as: UInt8.self) < 128 ? 0 : 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: inset, y: inset, width: image.width, height: image.height))
        guard let padded = context.makeImage() else { return (image, 0) }
        return (padded, inset)
    }
    private static func read(_ image: CGImage, _ tile: Tile) async throws -> [TileLine] {
        let input = input(image), size = CGSize(width: input.image.width, height: input.image.height)
        func place(_ box: NormalizedRect) -> CGRect {
            box.toImageCoordinates(size, origin: .upperLeft)
                .offsetBy(dx: tile.frame.minX - CGFloat(input.inset), dy: tile.frame.minY - CGFloat(input.inset))
                .intersection(tile.frame)
        }
        return try await request.perform(on: input.image).compactMap { observation in
            guard let found = observation.topCandidates(1).first else { return nil }
            let frame = place(observation.boundingBox)
            guard !frame.isEmpty else { return nil }
            let whole = TileLine([.init(found.string, frame: frame)], confidence: Double(found.confidence))
            // 只有可能跨边界的行才要逐词的位置，取一次不便宜。
            if frame.minX - frame.height > tile.core.minX || tile.core.minX == tile.frame.minX, frame.maxX + frame.height < tile.core.maxX || tile.core.maxX == tile.frame.maxX { return whole }
            var parts: [TileLine.Part] = []
            for word in TileLine.words(of: found.string) {
                guard let box = found.boundingBox(for: word.range) else { return whole }
                let part = place(box.boundingBox)
                guard !part.isEmpty else { return whole }
                parts.append(.init(String(found.string[word.range]), space: word.space, frame: part))
            }
            return parts.isEmpty ? nil : TileLine(parts, confidence: Double(found.confidence))
        }
    }
}

/// 本机工具直接使用同一套系统取字与排版，不经过剪贴板、选区面板或外接引擎。
package func recognizeLocalImage(_ image: ImageRef) async throws -> Recognition {
    try await VisionEngine(workload: nil).recognize(image, region: nil, following: ContentSource().current) { _, _ in }
}
