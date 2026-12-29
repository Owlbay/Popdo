import Contracts
import CoreGraphics
import Foundation
import OCRCommon
import Words

/// 一张图当成一条公式，认成 LaTeX。模型在应用里，只在本机算。含中文的公式认不准，评分会很低。
public struct FormulaEngine: OcrEngine {
    public let info = OcrEngineInfo(id: .init("formula"), title: tr("公式"), symbol: "function", isOnDevice: true, needsConfirmation: false, givesLines: true)
    private let workload: (any Workload)?, model: FormulaModel
    public init(workload: (any Workload)?) { self.init(workload: workload, folder: FormulaModel.bundled) }
    /// - Parameter folder: 模型在哪里，第一次用时才读。
    init(workload: (any Workload)?, folder: URL?) { self.workload = workload; model = FormulaModel(folder: folder) }

    /// 先把模型读进来，省得第一次认时等。读不进来就等真要认时再报。
    func prepare() async { try? await model.prepare() }

    public func recognize(_ image: ImageRef, region: CGRect?, following version: ContentVersion,
                          progress: @escaping @Sendable (Int, Int) -> Void) async throws(OcrFailure) -> Recognition {
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height), area = (region ?? full).integral.intersection(full)
        guard !area.isEmpty else { throw .failed }
        do {
            let job = try await workload?.begin(tr("识别公式"), .foreground)
            defer { job?.finish() }
            let hold = try await job?.take(.textRecognition, bytes: Int(area.width * area.height) * 4)
            defer { hold?.release() }
            guard let part = try image.cgImage().cropping(to: area) else { throw OcrFailure.failed }
            var lines: [OcrLine] = []
            if let pixels = FormulaPicture.pixels(of: part) {
                let found = try await model.read(pixels), text = LatexTidy.tidy(found.text)
                if !text.isEmpty { lines = [OcrLine(id: 0, text, confidence: found.confidence, frame: area)] }
            }
            return Recognition(lines: lines, order: .certain, engine: info.id, engineVersion: "pix2text-mfr-1.5", isOnDevice: true, region: region)
        } catch {
            if Task.isCancelled { throw .cancelled }
            switch error {
            case ActionError.stale: throw .stale
            case ActionError.cancelled, ActionError.disabled, is CancellationError: throw .cancelled
            default: throw .failed
            }
        }
    }
}
