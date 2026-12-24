import ActivityLedger
import Look
import SwiftUI

/// 「权限与数据」页的占用空间组（画板 BaseData 下半）。没有数据的行不出现，一行都没有时整组不出现。
struct StorageSection: View {
    let model: StorageModel
    var body: some View {
        let rows = model.rows
        if !rows.isEmpty { CardGroup("占用空间") { ForEach(rows) { line($0) } } }
    }
    private func line(_ row: StorageRow) -> some View {
        SettingsRow(.item, row.title, symbol: row.symbol) {
            Text(row.bytes.formatted(.byteCount(style: .file))).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
            if let label = row.label {
                let isDisabled = model.isDisabled(row)
                Button { Task { await model.press(row) } } label: {
                    // 各行的按钮一样宽，大小那一列才对得齐。
                    ZStack { Text("清除…").hidden(); Text(label) }
                        // 红字停用时系统不会自己变淡。
                        .foregroundStyle(label == "清除…" ? AnyShapeStyle(.failure) : AnyShapeStyle(.primary)).opacity(isDisabled ? 0.4 : 1)
                }
                .controlSize(.large).fixedSize()
                .disabled(isDisabled)
                .accessibilityLabel(spokenButton(label, for: row.title))
            }
        }
    }
}
