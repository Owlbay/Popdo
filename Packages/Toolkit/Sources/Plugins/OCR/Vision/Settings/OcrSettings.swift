import Contracts
import Look
import OCRCommon
import SwiftUI

/// 功能页上 OCR 的设置。组件关着时也能改，写进偏好，下一次开窗、取字时生效。
public struct OcrSettings: View {
    private let context: SettingsContext
    /// 没有外接 OCR 时为 nil，也就没有「服务」一行。
    private let source: (any OcrEngineSource)?
    @State private var preferences: OcrPreferences
    @State private var service: String
    @State private var watch: Subscription?
    public init(_ context: SettingsContext) {
        self.context = context
        source = try? context.service(.ocrEngines)
        _preferences = State(initialValue: .load(from: context.preferences))
        _service = State(initialValue: Self.service(source))
    }
    public var body: some View {
        CardGroup {
            SettingsRow(.item, Wording.copyStyle) {
                Picker(Wording.copyStyle, selection: Binding { preferences.copyStyle } set: { choose($0) }) { ForEach(OcrPreferences.CopyStyle.allCases, id: \.self) { Text(Wording.style($0)) } }
                    .labelsHidden().fixedSize().accessibilityIdentifier("ocr.copyStyle")
            }
            if source != nil {
                Button(action: openServices) {
                    SettingsRow(.item, Wording.service) {
                        HStack(spacing: 8) {
                            Text(service)
                            Image(systemName: "chevron.right").font(.system(size: 11)).accessibilityHidden(true)
                        }.foregroundStyle(.quiet)
                    }.contentShape(.rect)
                }.buttonStyle(.plain).accessibilityIdentifier("ocr.services")
            }
        }
        .onAppear {
            service = Self.service(source)
            watch = source?.changes.observe { service = Self.service(source) }
        }
        .onDisappear { watch = nil }
    }
    func openServices() { context.reveal.reveal(.services(purpose: "ocr")) }
    /// 首选的名字。首选找不到时不冒充是系统（SVC-01）。
    static func service(_ source: (any OcrEngineSource)?) -> String {
        guard let source, let id = source.preferred else { return Wording.system }
        return source.engines.first { $0.info.id == id }?.info.title ?? Wording.unusable
    }
    func choose(_ style: OcrPreferences.CopyStyle) {
        preferences.copyStyle = style
        var saved = OcrPreferences.load(from: context.preferences)
        saved.copyStyle = style
        try? context.preferences.save(saved)
    }
}
