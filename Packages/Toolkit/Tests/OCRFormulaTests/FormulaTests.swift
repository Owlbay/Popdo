import AppKit
import Contracts
import OCRCommon
@testable import OCRFormula
import Testing
import ToolkitTestSupport

@Suite struct 公式写法 {
    @Test(arguments: [
        (#"x = \cfrac { - b \pm \sqrt { b ^ { 2 } - 4 a c } } { 2 a }"#, #"x=\frac{-b\pm\sqrt{b^{2}-4ac}}{2a}"#),
        (#"\root 3 \of { x ^ { 2 } + 1 }"#, #"\sqrt[3]{x^{2}+1}"#),
        (#"\operatorname { s i n } ^ { 2 } \theta + \operatorname* { l i m } x"#, #"\sin^{2}\theta+\lim x"#),
        (#"\boldsymbol { y } = \boldsymbol { k x } + \mathbf { F }"#, #"{y}={kx}+\mathbf{F}"#),
        (#"\begin{aligned} { \frac { a } { b } = c } \\ \end{aligned}"#, #"\frac{a}{b}=c"#),
        (#"\begin{aligned} { a } & { { } = b } \\ { d } & { { } = e } \\ \end{aligned}"#, #"\begin{aligned}{a}&{{}=b}\\{d}&{{}=e}\end{aligned}"#),
        (#"\mathrm { A t t n } \alpha x \, y \ z"#, #"\mathrm{Attn}\alpha x\,y\ z"#),
        (#"\underset { n = 0 } { \overset { \infty } { \sum } } x"#, #"\sum_{n=0}^{\infty}x"#),
    ]) func 收拾成人写的样子(raw: String, clean: String) { #expect(LatexTidy.tidy(raw) == clean) }
    @Test func 没有字就是空的() { #expect(LatexTidy.tidy("  ") == "") }
}
@Suite struct 公式图片 {
    private func image(_ width: Int, _ height: Int, _ background: CGFloat, _ ink: CGFloat, _ mark: CGRect?) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(gray: background, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let mark { context.setFillColor(gray: ink, alpha: 1); context.fill(mark) }
        return context.makeImage()!
    }
    @Test func 一个颜色的图没有东西可认() { #expect(FormulaPicture.pixels(of: image(80, 40, 1, 0, nil)) == nil && FormulaPicture.pixels(of: image(80, 40, 0, 0, nil)) == nil) }
    @Test(arguments: [(1.0, 0.0), (0.1, 0.9)]) func 深浅都变成白底黑字_字占满中间(background: Double, ink: Double) throws {
        // 偏在一角的一块字。
        let pixels = try #require(FormulaPicture.pixels(of: image(400, 200, background, ink, CGRect(x: 300, y: 20, width: 40, height: 40)))), side = FormulaPicture.side
        #expect(pixels.count == side * side && pixels[0] > 240 && pixels[side * side - 1] > 240 && pixels[side / 2 * side + side / 2] < 15)
        #expect(pixels.count { $0 < 128 } > side * side / 5)   // 40 见方的字，四边各留 16
    }
}
/// 真的跑模型：仓库里的权重经假出口下载，核对、拼装、加载都与用户走同一条路。图是 KaTeX 排的。
@MainActor @Suite(.serialized, .timeLimit(.minutes(2))) final class 公式识别 {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "FormulaWeights-\(UUID().uuidString)"), store: FormulaModelStore
    init() async throws {
        let transport = FakeTransport(), weights = try #require(Bundle.module.url(forResource: "Weights", withExtension: nil))
        for (weight, name) in zip(FormulaSource.current.weights, ["encoder.bin", "decoder.bin"]) { transport.set(weight.file.url, try Data(contentsOf: weights.appending(path: name))) }
        store = FormulaModelStore(cache: folder, transport: transport, workload: nil)
        try await store.download()
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    static func picture(_ file: URL) throws -> CGImage { try #require(NSBitmapImageRep(data: Data(contentsOf: file))?.cgImage) }
    private func recognize(_ picture: CGImage) async throws -> Recognition {
        try await store.engine.recognize(ImageRef(copying: picture, scale: 2, owner: Ledger().host), region: nil, following: ContentSource().current) { _, _ in }
    }
    @Test(arguments: [("quadratic", #"x=\frac{-b\pm\sqrt{b^{2}-4ac}}{2a}"#), ("integral-dark", #"\int_{0}^{\infty}e^{-x^{2}}dx=\frac{\sqrt{\pi}}{2}"#), ("cube-root-small", #"\sqrt[3]{x^{2}+1}"#),
                      ("matrix", #"A=\left(\begin{matrix}{a}&{b}\\{c}&{d}\end{matrix}\right)"#)])
    func 印刷的公式认得对(name: String, latex: String) async throws {
        let file = try #require(Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Pictures")), found = try await recognize(Self.picture(file))
        #expect(found.lines.map(\.text) == [latex] && found.isOnDevice && found.order == .certain && found.engine != .system, "\(found.lines)")
    }
    private var blank: CGImage {
        let context = CGContext(data: nil, width: 200, height: 80, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(gray: 1, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: 200, height: 80))
        return context.makeImage()!
    }
    @Test func 空白图零行() async throws { #expect(try await recognize(blank).lines.isEmpty) }
    @Test func 取消后马上停() async throws {
        let file = try #require(Bundle.module.url(forResource: "matrix", withExtension: "png", subdirectory: "Pictures")), picture = try Self.picture(file)
        let task = Task { try await recognize(picture) }
        task.cancel()
        await #expect(throws: OcrFailure.cancelled) { try await task.value }
    }
    /// 换模型、改预处理时重跑整套：POPDO_FORMULAS=<放 png 的目录>，结果写成 json 交给打分脚本。平常跳过。
    @Test(.enabled(if: ProcessInfo.processInfo.environment["POPDO_FORMULAS"] != nil)) func 整套题出结果() async throws {
        let folder = URL(filePath: ProcessInfo.processInfo.environment["POPDO_FORMULAS"]!), engine = store.engine, owner = Ledger().host
        var rows: [[String: Any]] = [], times: [Double] = []
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter({ $0.pathExtension == "png" }).sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            let parts = file.deletingPathExtension().lastPathComponent.split(separator: "-"), start = ContinuousClock.now
            let line = try await engine.recognize(ImageRef(copying: Self.picture(file), scale: 2, owner: owner), region: nil, following: ContentSource().current) { _, _ in }.lines.first
            times.append((ContinuousClock.now - start) / .milliseconds(1))
            rows.append(["style": String(parts[0]), "i": Int(parts[1])!, "text": line?.text ?? "", "low": line?.confidence ?? 0])
        }
        try JSONSerialization.data(withJSONObject: rows).write(to: URL(filePath: ProcessInfo.processInfo.environment["POPDO_FORMULAS_OUT"]!))
        print("公式 \(rows.count) 张，首张 \(Int(times[0])) ms，中位 \(Int(times.sorted()[times.count / 2])) ms，最慢 \(Int(times.dropFirst().max()!)) ms")
    }
}
