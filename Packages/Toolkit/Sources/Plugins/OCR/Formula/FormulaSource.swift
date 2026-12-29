import Foundation
import Updates

/// 模型由哪些文件拼成：结构与词表随应用附带，权重要下载，地址、大小、SHA-256 都写死。
struct FormulaSource: Sendable {
    struct Weight: Sendable {
        /// 它属于哪个 `.mlmodelc`。
        let part: String, file: CheckedDownload
        func place(in folder: URL) -> URL { folder.appending(path: part).appending(path: "weights/weight.bin") }
    }
    static let vocabulary = "vocabulary.json"
    /// 发布的标签，也是放好以后的目录名。
    let tag: String, weights: [Weight]
    /// 随应用附带的那部分在哪里。
    let structure: URL?
    var size: Int { weights.reduce(0) { $0 + $1.file.size } }

    /// 换模型要用新标签：已装的版本一直认这几个地址。
    static let current: Self = {
        let tag = "model-formula-1"
        func weight(_ part: String, _ name: String, _ size: Int, _ sha256: String) -> Weight {
            let digits = Array(sha256), bytes = stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0..<$0 + 2]), radix: 16)! }
            return Weight(part: part, file: CheckedDownload(url: URL(string: "https://github.com/Owlbay/Popdo/releases/download/\(tag)/\(name)")!, size: size, sha256: Data(bytes)))
        }
        return Self(tag: tag, weights: [
            weight("encoder.mlmodelc", "formula-encoder.bin", 23_169_536, "1874bea46684854b31f470bc3218ed262246b55d9819dd86235adf4a5e2ec960"),
            weight("decoder.mlmodelc", "formula-decoder.bin", 6_704_024, "b7a508f4c45212b99595d21fed308a32bee862e106dd1e9d518d7650a2131798"),
        ], structure: FormulaModel.bundled)
    }()
}
