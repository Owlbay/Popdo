import AVFoundation
import Foundation
import StageCheck

/// 照清单里的参数生成合成输入。内容只由参数决定，不含任何人的数据。
enum Inputs {
    static func make(_ input: Inventory.Input, in folder: URL) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        switch input.kind {
        case .text: try (input.text ?? "").write(to: folder.appending(path: "\(input.id).txt"), atomically: true, encoding: .utf8)
        // 只写成文件，不出声。
        case .speech: try shell("/usr/bin/say", ["-v", input.voice ?? "", "-o", folder.appending(path: "\(input.id).aiff").path, input.text ?? ""])
        case .files: try files(input.count ?? 0, in: folder.appending(path: input.id))
        case .video: try await video(input, to: folder.appending(path: "\(input.id).mp4"))
        }
    }
    /// 每个目录 100 个空文件，三层。名称中英文与后缀轮换，好验证拼音、后缀与目录过滤。
    private static func files(_ count: Int, in root: URL) throws {
        let words = ["季度报告", "会议记录", "invoice", "产品照片", "backup", "合同扫描", "notes", "行程安排"], types = ["pdf", "docx", "png", "txt", "xlsx"]
        for index in 0..<count {
            let folder = root.appending(path: "\(index / 10_000)/\(index / 100 % 100)")
            if index % 100 == 0 { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            let path = folder.appending(path: "\(words[index % words.count])-\(index).\(types[index % types.count])").path
            guard FileManager.default.createFile(atPath: path, contents: nil) else { throw StageError("写不了 \(path)") }
        }
    }
    /// 一个方块匀速横穿渐变底色：每帧都有变化，编码与转码都闲不下来。
    private static func video(_ input: Inventory.Input, to url: URL) async throws {
        let width = input.width ?? 1920, height = input.height ?? 1080, fps = input.fps ?? 30, frames = Int((input.seconds ?? 1) * Double(fps))
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let track = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: track, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        writer.add(track)
        guard writer.startWriting() else { throw writer.error ?? StageError("视频写不了") }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<frames {
            while !track.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { throw StageError("视频帧分配不了") }
            CVPixelBufferLockBaseAddress(buffer, [])
            let row = CVPixelBufferGetBytesPerRow(buffer), base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), side = height / 4, left = frame * 12 % (width - side)
            for y in 0..<height {
                memset(base + y * row, Int32((y * 160 / height + frame) % 200 + 20), width * 4)
                if y >= side, y < 2 * side { memset(base + y * row + left * 4, 255, side * 4) }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))) else { throw writer.error ?? StageError("视频写不了") }
        }
        track.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }
}
