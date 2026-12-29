import CoreML
import Foundation

/// 模型本身：图先过编码器，再由解码器一次写一个词。第一次用才读进来，跟着引擎一起放掉。
actor FormulaModel {
    /// 缓存的长度，也是一条公式最多写几个词。
    private static let longest = 512
    private static let layers = 6, heads = 8, depth = 32
    /// 词表里的「开始」与「结束」。
    private static let start = 1, end = 2
    private struct Parts { let encoder: MLModel, decoder: MLModel, words: [String] }
    /// 随应用附带的那一份。
    static let bundled = Bundle.module.url(forResource: "Model", withExtension: nil)
    private let folder: URL?
    private var parts: Parts?
    /// - Parameter folder: 里面有 `encoder.mlmodelc`、`decoder.mlmodelc` 与 `vocabulary.json`。
    init(folder: URL?) { self.folder = folder }

    func prepare() async throws { _ = try await load() }
    private func load() async throws -> Parts {
        if let parts { return parts }
        guard let folder else { throw CocoaError(.fileNoSuchFile) }
        let options = MLModelConfiguration()
        options.computeUnits = .cpuAndGPU
        guard let list = FileManager.default.contents(atPath: folder.appending(path: "vocabulary.json").path) else { throw CocoaError(.fileNoSuchFile) }
        let words = try JSONDecoder().decode([String].self, from: list)
        let new = Parts(encoder: try await MLModel.load(contentsOf: folder.appending(path: "encoder.mlmodelc"), configuration: options),
                        decoder: try await MLModel.load(contentsOf: folder.appending(path: "decoder.mlmodelc"), configuration: options), words: words)
        parts = new
        return new
    }

    /// - Parameter pixels: `FormulaPicture` 给的灰度。
    /// - Returns: confidence 是各个词里最没把握的那一个。
    func read(_ pixels: [UInt8]) async throws -> (text: String, confidence: Double) {
        let parts = try await load(), side = FormulaPicture.side
        let picture = try MLMultiArray(shape: [1, 3, side, side] as [NSNumber], dataType: .float16)
        picture.withUnsafeMutableBufferPointer(ofType: Float16.self) { to, _ in
            for i in pixels.indices { let value = Float16(Float(pixels[i]) / 127.5 - 1); for channel in 0..<3 { to[channel * pixels.count + i] = value } }
        }
        try Task.checkCancellation()
        let seen = try Self.run(parts.encoder, ["image": picture])
        let longest = Self.longest, shape = [Self.layers, Self.heads, longest, Self.depth] as [NSNumber]
        let keys = try MLMultiArray(shape: shape, dataType: .float16), values = try MLMultiArray(shape: shape, dataType: .float16)
        let mask = try MLMultiArray(shape: [1, 1, 1, longest + 1] as [NSNumber], dataType: .float16)
        let token = try MLMultiArray(shape: [1, 1], dataType: .int32), position = try MLMultiArray(shape: [1], dataType: .int32)
        for cache in [keys, values] { cache.withUnsafeMutableBufferPointer(ofType: Float16.self) { to, _ in to.update(repeating: 0) } }
        // 还没写到的位置都挡住，最后一格是当前这个词自己。
        mask.withUnsafeMutableBufferPointer(ofType: Float16.self) { to, _ in to.update(repeating: -10000); to[longest] = 0 }
        var last = Self.start, text = "", confidence = 1.0
        for step in 0..<longest {
            try Task.checkCancellation()
            token[0] = last as NSNumber; position[0] = step as NSNumber
            let out = try Self.run(parts.decoder, [
                "token": token, "position": position, "past_k": keys, "past_v": values, "mask": mask,
                "cross_k": try Self.array("cross_k", seen), "cross_v": try Self.array("cross_v", seen)])
            last = try Self.array("next", out)[0].intValue
            if last == Self.end { return (text, confidence) }
            confidence = min(confidence, try Self.array("probability", out)[0].doubleValue)
            if parts.words.indices.contains(last) { text += parts.words[last] }
            Self.keep(try Self.array("new_k", out), in: keys, at: step); Self.keep(try Self.array("new_v", out), in: values, at: step)
            mask.withUnsafeMutableBufferPointer(ofType: Float16.self) { to, _ in to[step] = 0 }
        }
        return (text, 0)   // 写满了还没停，多半是在原地重复
    }
    /// 一步只有几毫秒，就在这个 actor 上同步算。
    private static func run(_ model: MLModel, _ inputs: [String: Any]) throws -> any MLFeatureProvider { try model.prediction(from: MLDictionaryFeatureProvider(dictionary: inputs)) }
    private static func array(_ name: String, _ from: any MLFeatureProvider) throws -> MLMultiArray {
        guard let array = from.featureValue(for: name)?.multiArrayValue else { throw CocoaError(.coderValueNotFound) }
        return array
    }
    /// 这一步算出的键或值，写进缓存的第 step 格。两边的步长都照实际的来：系统给的数组常有对齐用的空隙。
    private static func keep(_ new: MLMultiArray, in cache: MLMultiArray, at step: Int) {
        new.withUnsafeBufferPointer(ofType: Float16.self) { from in
            let a = new.strides.map(\.intValue)
            cache.withUnsafeMutableBufferPointer(ofType: Float16.self) { to, b in
                for layer in 0..<layers { for head in 0..<heads { for i in 0..<depth { to[layer * b[0] + head * b[1] + step * b[2] + i * b[3]] = from[layer * a[0] + head * a[1] + i * a[3]] } } }
            }
        }
    }
}
