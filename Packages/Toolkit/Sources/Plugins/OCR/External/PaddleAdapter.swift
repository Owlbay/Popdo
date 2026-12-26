import CoreGraphics
import ExternalRequests
import Foundation
import OCRCommon
import Providers

/// PaddleOCR 的 `/ocr`。发一张 PNG，收回逐行的文字、评分与位置。
struct PaddleAdapter: ExternalAdapter {
    private struct Body: Encodable { var file: Data, fileType = 1 }   // 1 是图片；Data 照默认写成 Base64

    func draft(_ png: Data, for service: ServiceConfiguration) throws(ExternalError) -> RequestDraft {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let body = try? encoder.encode(Body(file: png)) else { throw .malformed }
        // 地址可以带着接口名填，也可以只填到主机。
        return RequestDraft(path: service.endpoint.url.path().split(separator: "/").last == "ocr" ? "" : "ocr", body: .data(body, contentType: "application/json"), content: .image(png))
    }
    func authentication(for draft: RequestDraft, service: ServiceConfiguration, secret: Secret?, at date: Date) throws(ExternalError) -> Authentication { .bearer(secret) }
    func reader() -> WholeResponse<[OcrLine]> { WholeResponse(Self.parse) }

    /// 位置是所发图片的像素。文字、评分、位置三个数组等长才对得上号，否则只留文字。
    static func parse(_ data: Data) throws -> [OcrLine] {
        guard let page = try JSONDecoder().decode(Answer.self, from: data).result.ocrResults.first?.prunedResult else { throw ExternalError.badResponse }
        let texts = page.rec_texts, frames = page.isMoved ? nil : page.rec_polys?.compactMap(box), scores = page.rec_scores
        let isWhole = page.rec_polys?.count == texts.count && scores?.count == texts.count
        return texts.indices.filter { texts[$0].contains { !$0.isWhitespace } }.enumerated().map { id, index in
            OcrLine(id: id, texts[index], confidence: isWhole ? scores?[index] : nil, frame: isWhole && frames?.count == texts.count ? frames?[index] : nil)
        }
    }
    /// 多边形的外接矩形。
    private static func box(_ points: [[Double]]) -> CGRect? {
        guard points.count > 2, points.allSatisfy({ $0.count == 2 }) else { return nil }
        let x = points.map { $0[0] }, y = points.map { $0[1] }, frame = CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
        return frame.isEmpty ? nil : frame
    }

    private struct Answer: Decodable {
        struct Result: Decodable { var ocrResults: [Entry] }
        struct Entry: Decodable { var prunedResult: Page }
        var result: Result
    }
    private struct Page: Decodable {
        struct Preparation: Decodable {
            struct Settings: Decodable { var use_doc_unwarping: Bool? }
            var angle: Int?, model_settings: Settings?
        }
        var rec_texts: [String], rec_scores: [Double]?, rec_polys: [[[Double]]]?
        /// 服务先把图转正或展平过，位置说的是那张图，对不回原图。
        var isMoved: Bool
        private enum Key: CodingKey { case rec_texts, rec_scores, rec_polys, doc_preprocessor_res }
        init(from decoder: any Decoder) throws {
            let box = try decoder.container(keyedBy: Key.self)
            rec_texts = try box.decode([String].self, forKey: .rec_texts)
            rec_scores = try? box.decode([Double].self, forKey: .rec_scores)
            rec_polys = try? box.decode([[[Double]]].self, forKey: .rec_polys)
            let preparation = try? box.decode(Preparation.self, forKey: .doc_preprocessor_res)
            isMoved = preparation?.model_settings?.use_doc_unwarping == true || (preparation?.angle ?? 0) > 0   // -1 是没有判断方向
        }
    }
}

extension ProviderSupport {
    /// PaddleOCR 的测试：认得出样图里的数字才算能用。
    public static let paddleOCR = ProviderSupport(.paddleOCR, for: .ocr, adapter: PaddleAdapter(), sample: { ProviderSample.png }) { lines throws(ExternalError) in
        ProviderVerdict(lines.contains { $0.text.contains(ProviderSample.digits) } ? .verified : .incompatible("认不出样图"))   // 不译：存盘，T23 改存代号
    }
}
