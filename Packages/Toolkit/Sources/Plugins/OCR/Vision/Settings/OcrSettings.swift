import Contracts
import Look
import OCRCommon
import SwiftUI

/// 功能页上识字的设置。组件关着时也能改，写进偏好，下一次开窗、取字时生效。
public struct OcrSettings: View {
    private let context: SettingsContext
    @State private var preferences: OcrPreferences
    public init(_ context: SettingsContext) {
        self.context = context
        _preferences = State(initialValue: .load(from: context.preferences))
    }
    public var body: some View {
        CardGroup {
            SettingsRow(.item, Wording.copyStyle) {
                Picker(Wording.copyStyle, selection: Binding { preferences.copyStyle } set: { choose($0) }) { ForEach(OcrPreferences.CopyStyle.allCases, id: \.self) { Text(Wording.style($0)) } }
                    .labelsHidden().fixedSize().accessibilityIdentifier("ocr.copyStyle")
            }
        }
    }
    func choose(_ style: OcrPreferences.CopyStyle) {
        preferences.copyStyle = style
        var saved = OcrPreferences.load(from: context.preferences)
        saved.copyStyle = style
        try? context.preferences.save(saved)
    }
}
