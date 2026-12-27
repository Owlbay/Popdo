import AppWords
import Contracts
import Look
import SwiftUI

/// 交入内容时面板各部分的尺寸（画板 BaseDrop、BaseDropStates）。视图照它画，面板照它算高度。
@MainActor enum IntakeLayout {
    static let header: CGFloat = 76, gap: CGFloat = 56, dropZone: CGFloat = 120, margin: CGFloat = 8, row: CGFloat = 44
    static let thumbnail = CGSize(width: 84, height: 48)
    /// 拖到面板上时至少这么高。
    static let hovering = dropZone + margin * 2

    static func height(of model: IntakeModel) -> CGFloat {
        var height = header
        if model.gap != nil { height += gap }
        if !model.rows.isEmpty { height += CGFloat(model.rows.count) * row + margin * 2 }
        if model.problem != nil { height += SearchLayout.strip + margin + (model.rows.isEmpty ? margin : 0) }
        return height
    }
}

struct IntakeView: View {
    let model: IntakeModel

    var body: some View {
        VStack(spacing: 0) {
            switch model.stage {
            case .reading(let name): header(name: name, detail: nil) { tile { ProgressView().controlSize(.small).accessibilityLabel(tr("正在读取")) } }
            case .item(let item): header(name: item.name, detail: item.detail) { picture(of: item) }
            case .failed(let failure): failed(failure)
            case nil: EmptyView()
            }
            if case .item = model.stage {
                VStack(spacing: 0) {
                    if let gap = model.gap { self.gap(gap) }
                    if !model.rows.isEmpty { list }
                    if let problem = model.problem { strip(problem).padding(.top, model.rows.isEmpty ? IntakeLayout.margin : 0) }
                }.frame(maxWidth: .infinity).overlay(alignment: .top) { Divider() }
            }
        }
    }

    private func header(name: String, detail: String?, @ViewBuilder picture: () -> some View) -> some View {
        HStack(spacing: 14) {
            picture()
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 16)).truncationMode(.middle)
                if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(.quiet) }
            }.lineLimit(1).accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            cross(tr("移除"))
        }.padding(.leading, 20).padding(.trailing, 14).frame(height: IntakeLayout.header)
    }
    @ViewBuilder private func picture(of item: IntakeItem) -> some View {
        if let image = item.thumbnail {
            // 填满格子，多出来的裁掉，留左上角：截图的开头最认得出是哪张。
            Color.white.frame(width: IntakeLayout.thumbnail.width, height: IntakeLayout.thumbnail.height)
                .overlay(alignment: .topLeading) { Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fill).frame(width: IntakeLayout.thumbnail.width, height: IntakeLayout.thumbnail.height, alignment: .topLeading) }
                .clipShape(.rect(cornerRadius: 5)).overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.black.opacity(0.18)) }.accessibilityHidden(true)
        } else { tile { Image(systemName: item.symbol).font(.system(size: 20)).accessibilityHidden(true) } }
    }
    private func tile(@ViewBuilder _ content: () -> some View) -> some View {
        content().frame(width: 44, height: 44).background(.control, in: .rect(cornerRadius: 9))
    }
    private func cross(_ name: String) -> some View {
        Button { model.clear() } label: { Image(systemName: "xmark").font(.system(size: 14)).frame(width: 32, height: 32).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(name).accessibilityLabel(name)
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(model.rows) { row in
                let isSelected = row.id == model.selection
                ResultRow(isSelected: isSelected, height: IntakeLayout.row) { model.select(row.id) } run: { model.select(row.id); model.execute() } content: {
                    Image(systemName: row.symbol).font(.system(size: 15)).frame(width: 19)
                    Text(row.title).font(.system(size: 15)).lineLimit(1)
                    Spacer(minLength: 0)
                    if isSelected { if model.isRunning { ProgressView().controlSize(.small) } else { Text("⏎").font(.system(size: 13)).rowDetail() } }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(row.title).accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction(.default) { model.select(row.id); model.execute() }
            }
        }.padding(IntakeLayout.margin).accessibilityElement(children: .contain).accessibilityLabel(tr("能做的事"))
    }
    private func gap(_ gap: IntakeModel.Gap) -> some View {
        HStack(spacing: 10) {
            Text(gap.text).font(.system(size: 13)).foregroundStyle(.quiet)
            Spacer(minLength: 0)
            if let id = gap.component { Button(tr("去开启")) { model.enable(id) }.buttonStyle(.borderedProminent).controlSize(.large).disabled(model.isRunning) }
        }.padding(.leading, 20).padding(.trailing, 14).frame(height: IntakeLayout.gap)
    }
    /// 与搜索列表末尾的提示条同一个样子。
    private func strip(_ problem: IntakeModel.Gap) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 14)).frame(width: 17).foregroundStyle(.warning).accessibilityHidden(true)
            Text(problem.text).font(.system(size: 13)).lineLimit(2)
            Spacer(minLength: 0)
            if let id = problem.component { Button(tr("去开启")) { model.enable(id) }.controlSize(.large) }
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(height: SearchLayout.strip).background(.warningFill, in: .rect(cornerRadius: 9))
        .padding(.horizontal, IntakeLayout.margin).padding(.bottom, IntakeLayout.margin)
    }
    private func failed(_ failure: IntakeFailure) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 17)).frame(width: 20).foregroundStyle(.failure).accessibilityHidden(true)
            Text(failure.text).font(.system(size: 14)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if failure.offersPick { Button(tr("选图片…")) { model.execute() }.controlSize(.large) }
            cross(tr("关闭"))
        }.padding(.leading, 20).padding(.trailing, 14).frame(height: IntakeLayout.header)
    }
}

/// 拖到面板上时盖满整个面板。
struct DropZone: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.to.line").font(.system(size: 17)).frame(width: 20).accessibilityHidden(true)
            Text(tr("松手放入")).font(.system(size: 15))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.tint, style: StrokeStyle(lineWidth: 2, dash: [6, 5])) }
        .padding(IntakeLayout.margin)
    }
}
