import CoreGraphics
import ExternalRequests
import Foundation
import OCRCommon
@testable import OCRExternal
import Providers
import Testing

/// 照公开文档写的返回：上下两行，第二行识别框是斜的。
enum PaddleSample {
    static let page = #""rec_texts":["Login failed","拒绝访问"],"rec_scores":[0.98,0.42],"rec_polys":[[[10,8],[110,8],[110,24],[10,24]],[[12,31],[90,29],[91,47],[13,49]]]"#
    static func answer(_ page: String = page) -> String {
        #"{"logId":"1","errorCode":0,"errorMsg":"Success","result":{"ocrResults":[{"prunedResult":{"model_settings":{"use_doc_preprocessor":false},\#(page)},"ocrImage":null}],"dataInfo":{"width":200,"height":100,"type":"image"}}}"#
    }
}

@Suite struct PaddleOCR格式 {
    private func service(_ address: String = "https://ocr.example.invalid/ocr") throws -> ServiceConfiguration {
        ServiceConfiguration(id: "s", name: "PaddleOCR", kind: "paddleocr", purpose: .ocr, endpoint: try ServiceEndpoint(address))
    }
    private func parse(_ page: String) throws -> [OcrLine] { try PaddleAdapter.parse(Data(PaddleSample.answer(page).utf8)) }

    @Test func 请求只有图和类型() throws {
        let png = ProviderSample.png, draft = try PaddleAdapter().draft(png, for: try service())
        guard case .data(let body, "application/json") = draft.body else { Issue.record("正文不是 JSON"); return }
        #expect(String(decoding: body, as: UTF8.self) == #"{"file":"\#(png.base64EncodedString())","fileType":1}"#)
        #expect(draft.method == .post && draft.content == .image(png) && draft.details.isEmpty && draft.fee == .byService && draft.headers.isEmpty && draft.query.isEmpty)
    }
    @Test func 地址带不带接口名都行() throws {
        for (address, path) in [("https://a.invalid/ocr", ""), ("https://a.invalid/ocr/", ""), ("https://a.invalid", "ocr"), ("http://127.0.0.1:8080/", "ocr"), ("https://a.invalid/team", "ocr")] {
            #expect(try PaddleAdapter().draft(ProviderSample.png, for: try service(address)).path == path, "\(address)")
        }
    }
    @Test func 逐行的文字_评分与外接矩形() throws {
        #expect(try PaddleAdapter.parse(Data(PaddleSample.answer().utf8)) == [
            OcrLine(id: 0, "Login failed", confidence: 0.98, frame: CGRect(x: 10, y: 8, width: 100, height: 16)),
            OcrLine(id: 1, "拒绝访问", confidence: 0.42, frame: CGRect(x: 12, y: 29, width: 79, height: 20)),
        ])
    }
    @Test func 三个数组不等长时只留文字() throws {
        let plain = [OcrLine(id: 0, "a"), OcrLine(id: 1, "b")], polys = "[[[0,0],[9,0],[9,9]],[[0,20],[9,20],[9,29]]]"
        #expect(try parse(#""rec_texts":["a","b"],"rec_scores":[0.9],"rec_polys":\#(polys)"#) == plain)
        #expect(try parse(#""rec_texts":["a","b"],"rec_scores":[0.9,0.8],"rec_polys":[[[0,0],[9,0],[9,9]]]"#) == plain)
        #expect(try parse(#""rec_texts":["a","b"]"#) == plain)
        #expect(try parse(#""rec_texts":["a","b"],"rec_scores":["高",0.8],"rec_polys":\#(polys)"#) == plain)
        #expect(try parse(#""rec_texts":["a","b"],"rec_scores":[0.9,0.8],"rec_polys":\#(polys)"#).allSatisfy { $0.confidence != nil && $0.frame != nil })
    }
    @Test func 位置有一个不成形就都不要_评分照留() throws {
        let lines = try parse(#""rec_texts":["a","b"],"rec_scores":[0.9,0.8],"rec_polys":[[[0,0],[9,0],[9,9]],[[5,5]]]"#)
        #expect(lines.map(\.confidence) == [0.9, 0.8] && lines.map(\.frame) == [nil, nil])
    }
    @Test func 服务转正或展平过图片_位置对不回原图_不用() throws {
        for (preparation, isKept) in [(#"{"angle":90,"model_settings":{"use_doc_unwarping":false}}"#, false), (#"{"angle":0,"model_settings":{"use_doc_unwarping":true}}"#, false),
                                      (#"{"angle":0,"model_settings":{"use_doc_unwarping":false}}"#, true), (#"{"angle":-1}"#, true)] {
            let lines = try parse(PaddleSample.page + #","doc_preprocessor_res":\#(preparation)"#)
            #expect(lines.allSatisfy { ($0.frame != nil) == isKept && $0.confidence != nil }, "\(preparation)")
        }
    }
    @Test func 空行不要_其余仍对得上() throws {
        let lines = try parse(#""rec_texts":["a"," ","c"],"rec_scores":[0.9,0.1,0.7],"rec_polys":[[[0,0],[9,0],[9,9]],[[0,20],[9,20],[9,29]],[[0,40],[9,40],[9,49]]]"#)
        #expect(lines.map(\.text) == ["a", "c"] && lines.map(\.id) == [0, 1] && lines.map(\.confidence) == [0.9, 0.7] && lines[1].frame?.minY == 40)
        #expect(try parse(#""rec_texts":[],"rec_scores":[],"rec_polys":[]"#).isEmpty)
    }
    @Test func 格式不对不算结果() {
        for text in ["", "<html></html>", "{}", #"{"errorCode":500,"errorMsg":"坏了"}"#, #"{"result":{"ocrResults":[]}}"#, #"{"result":{"ocrResults":[{"prunedResult":{}}]}}"#] {
            var reader = PaddleAdapter().reader()
            #expect(throws: ExternalError.badResponse, "\(text)") { _ = try reader.receive(Data(text.utf8)); return try reader.finish() }
        }
    }
}
