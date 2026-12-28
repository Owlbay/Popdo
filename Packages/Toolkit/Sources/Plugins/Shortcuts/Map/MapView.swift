import Contracts
import Look
import SwiftUI
import Words

/// 整表：一栏一栏的快捷键，下面一条底栏。大小与分栏都是模型给的，这里只照着画。
struct MapView: View {
    static let fieldFont: CGFloat = 13
    let model: MapModel, field: NSTextField

    var body: some View {
        let isSheet = model.stage == .sheet
        VStack(spacing: 0) {
            if isSheet { SheetTable(model: model).padding(SheetLayout.padding) } else { reading }
            // 正在读取时底栏也在，只是没有高度：里面的输入框不能移出再放回。
            MapFooter(model: model, field: field).frame(height: isSheet ? SheetLayout.footer : 0).opacity(isSheet ? 1 : 0).clipped()
        }
        .frame(width: model.size.width, height: model.size.height)
    }
    private var reading: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text(model.front.map { model.isReading ? tr("正在读取「\($0.name)」的菜单") : tr("正在读取快捷键") } ?? tr("正在读取快捷键")).font(.system(size: 13)).foregroundStyle(.quiet).lineLimit(2).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24).frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityElement(children: .combine)
    }
}

private struct SheetTable: View {
    let model: MapModel
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        let layout = model.layout, tier = layout.tier
        HStack(alignment: .top, spacing: 0) {
            if let notice = model.list?.notice { NoticeView(notice: notice, model: model).frame(width: tier.columnWidth * CGFloat(layout.reserved), height: layout.height) }
            ForEach(Array(layout.columns.enumerated()), id: \.offset) { index, column in
                ColumnView(column: column, model: model, tier: tier)
                    .padding(.horizontal, 8).frame(width: tier.columnWidth, height: layout.height, alignment: .top)
                    // 最左边那一栏的左边不画线。
                    .overlay(alignment: .leading) { if index + layout.reserved != model.first { HStack(spacing: 0) { Divider() } } }
                    .accessibilityElement(children: .contain)
            }
        }
        .offset(x: -model.offset)
        .animation(reducesMotion || model.drag != 0 ? nil : .easeOut(duration: 0.18), value: model.offset)
        .frame(width: model.tableWidth, height: layout.height, alignment: .topLeading)
        .clipped().contentShape(Rectangle())
        .accessibilityElement(children: .contain).accessibilityLabel(tr("快捷键"))
        .accessibilityScrollAction { edge in
            switch edge {
            case .leading: model.scroll(by: -1)
            case .trailing: model.scroll(by: 1)
            case .top, .bottom: break
            }
        }
    }
}

/// 左边占两栏的说明：为什么没有当前应用的快捷键，能做什么。
private struct NoticeView: View {
    let notice: MapList.Notice, model: MapModel

    var body: some View {
        VStack(spacing: 12) {
            if let icon = model.front?.icon { Image(nsImage: icon).resizable().frame(width: 28, height: 28).accessibilityHidden(true) }
            switch notice {
            case .needsPermission(let app):
                Text(tr("列出「\(app)」的快捷键")).font(.system(size: 13, weight: .medium))
                Text(tr("需要「\(Permission.accessibility.nameInSettings)」权限")).font(.system(size: 12)).foregroundStyle(.quiet)
                if model.canAllow { Button(tr("去允许")) { model.allow() }.controlSize(.large) }
            case .unreadable(let app):
                Text(tr("读不了「\(app)」的菜单")).font(.system(size: 13))
                if model.isReading { ProgressView().controlSize(.small).accessibilityLabel(tr("正在读取「\(app)」的菜单")) }
                else { Button(tr("重试")) { model.retry() }.controlSize(.large).help(model.isHeld ? "" : MapComponent.retryKey.displayText) }
            case .noKeys(let app): Text(tr("「\(app)」的菜单里没有快捷键")).font(.system(size: 13))
            }
        }
        .multilineTextAlignment(.center).padding(.horizontal, 16).accessibilityElement(children: .contain)
    }
}

private struct ColumnView: View {
    let column: SheetLayout.Column, model: MapModel, tier: SheetLayout.Tier

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(column.items.enumerated()), id: \.offset) { index, item in
                Group {
                    switch item.kind {
                    case .title(let id, let text): GroupTitle(text: text, group: group(id), icon: model.front?.icon, tier: tier)
                    case .row(let id): if let row = model.row(id: id) { rowView(row) }
                    }
                }
                .frame(height: item.height).padding(.top, index == 0 ? 0 : item.y - column.items[index - 1].bottom)
            }
        }
    }
    private func group(_ id: String) -> MapGroup? { model.list?.front.first { $0.id == id } }
    private func rowView(_ row: MapRow) -> some View {
        RowView(row: row, tier: tier, isSelected: row.id == model.selection, isHit: model.hits?.contains(row.id), isHeld: model.isHeld) { model.select(row.id) } run: { model.select(row.id); model.go() }
    }
}
extension SheetLayout.Item { fileprivate var bottom: CGFloat { y + height } }

private struct GroupTitle: View {
    let text: String, group: MapGroup?, icon: NSImage?, tier: SheetLayout.Tier

    var body: some View {
        let isConflict = group?.kind == .conflict
        HStack(spacing: 7) {
            if isConflict { Image(systemName: "exclamationmark.triangle").font(.system(size: tier.titleFont - 3)).accessibilityHidden(true) }
            if group?.hasIcon == true, let icon { Image(nsImage: icon).resizable().frame(width: tier.titleFont + 3, height: tier.titleFont + 3).accessibilityHidden(true) }
            Text(text).font(.system(size: tier.titleFont, weight: .semibold)).lineLimit(1).help(text)
        }
        .foregroundStyle(isConflict ? Color.warning : .primary)
        .padding(EdgeInsets(top: 0, leading: 8, bottom: 4, trailing: 8)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .ignore).accessibilityLabel(text).accessibilityAddTraits(.isHeader)
    }
}

/// 键不画框：上百个框挤在一起反而看不清。
private struct RowView: View {
    let row: MapRow, tier: SheetLayout.Tier, isSelected: Bool
    /// 不在查找时为 nil。
    let isHit: Bool?
    /// 按住显示的只能看，不能点。
    let isHeld: Bool
    let select: () -> Void, run: () -> Void

    @ViewBuilder var body: some View {
        if row.isSelectable, isHeld {
            line.accessibilityElement(children: .ignore).accessibilityLabel(row.spoken)
        } else if row.isSelectable {
            line
                // 单击选中，双击前往，与搜索面板相同。
                .simultaneousGesture(TapGesture(count: 2).onEnded(run)).simultaneousGesture(TapGesture().onEnded(select))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.spoken)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction(.default, run)
        } else {
            Text(row.name).font(.system(size: tier.rowFont - 1)).foregroundStyle(.quiet).lineLimit(2).minimumScaleFactor(0.9)
                .padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).opacity(isHit == false ? 0.22 : 1)
        }
    }
    private var line: some View {
        HStack(alignment: row.isConflict ? .top : .center, spacing: 8) {
            HStack(spacing: 0) {
                Text(row.modifiers).tracking(1).lineLimit(1).fixedSize().frame(width: tier.modifierWidth, alignment: .trailing)
                Text(row.key).fontWeight(.semibold).lineLimit(1).fixedSize().frame(minWidth: row.key.count > 1 ? 30 : 24)
            }
            .foregroundStyle(row.isDimmed || row.isKeyDimmed ? Color.quiet : .primary)
            VStack(alignment: .leading, spacing: 1) {
                RowName(row: row)
                if row.isConflict, let reason = row.reason { Text(reason).font(.system(size: tier.rowFont - 2, weight: .medium)).foregroundStyle(.warning).lineLimit(1).minimumScaleFactor(0.85).help(row.hint) }
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: tier.rowFont))
        .padding(.trailing, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(isSelected || isHit == true ? Color.control : .clear, in: .rect(cornerRadius: 6))
        // 命中的都有底色，其中选中的另加一圈才认得出。
        .overlay { if isSelected, isHit == true { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 1.5) } }
        .opacity(isHit == false ? 0.22 : 1)
        .contentShape(Rectangle())
    }
}
/// 名称。单独一个视图：行上的旁白把悬停说明盖住了，测试从这里看。
struct RowName: View {
    let row: MapRow
    var body: some View { Text(row.name).lineLimit(1).truncationMode(.tail).foregroundStyle(row.isDimmed ? Color.quiet : .primary).help(row.hint) }
}
