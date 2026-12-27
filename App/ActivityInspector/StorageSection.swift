import ActivityLedger
import AppWords
import Look
import SwiftUI

/// 「权限与数据」页的占用空间组（画板 BaseData 下半）。没有数据的行不出现，一行都没有时整组不出现。
struct StorageSection: View {
    let model: StorageModel
    var body: some View {
        let rows = model.rows
        if !rows.isEmpty { CardGroup(tr("占用空间")) { ForEach(rows) { line($0) } } }
    }
    private func line(_ row: StorageRow) -> some View {
        SettingsRow(.item, row.title, symbol: row.symbol) {
            Text(Words.size(row.bytes)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.quiet)
            if let label = row.label {
                let isDisabled = model.isDisabled(row)
                Button { Task { await model.press(row) } } label: { StorageButtonLabel(row: row, isDisabled: isDisabled) }
                .controlSize(.large).fixedSize()
                .disabled(isDisabled)
                .accessibilityLabel(spokenButton(label, for: row.title))
            }
        }
    }
}
struct StorageButtonLabel: View {
    let row: StorageRow, isDisabled: Bool
    var body: some View {
        // 各行的按钮一样宽，大小那一列才对得齐。
        ZStack { Text(tr("清除…")).hidden(); Text(row.label ?? "") }
            // 红字停用时系统不会自己变淡。
            .foregroundStyle(row.isDestructive ? AnyShapeStyle(.failure) : AnyShapeStyle(.primary)).opacity(isDisabled ? 0.4 : 1)
    }
}
