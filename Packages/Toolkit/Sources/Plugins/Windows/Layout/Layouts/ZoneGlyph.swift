import SwiftUI

/// 分区示意图：外框是屏幕，实心块是窗口落点。颜色跟随前景色，块上的符号是镂空的，放在什么底色上都成立。
struct ZoneGlyph: View {
    /// nil 是「不吸附」。
    let action: LayoutAction?
    var size = CGSize(width: 50, height: 33)

    var body: some View {
        Canvas { context, _ in
            switch action {
            case .previousDisplay, .nextDisplay: drawDisplays(&context)
            case .restore: drawRestore(&context)
            case nil: drawNone(&context)
            default: drawZone(&context)
            }
        }.frame(width: size.width, height: size.height).accessibilityHidden(true)
    }

    private var middle: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }
    private func drawScreen(_ context: inout GraphicsContext, _ rect: CGRect, dash: [CGFloat] = []) {
        context.stroke(Path(roundedRect: rect, cornerRadius: 3.5, style: .circular), with: .foreground, style: StrokeStyle(lineWidth: 1.3, dash: dash))
    }
    private func line(_ width: CGFloat = 1.8) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
    /// 实心块，上面挖出一个符号。
    private func drawBlock(_ context: inout GraphicsContext, _ rect: CGRect, radius: CGFloat, mark: Path = Path(), width: CGFloat = 1.8) {
        context.drawLayer {
            $0.fill(Path(roundedRect: rect, cornerRadius: radius, style: .circular), with: .foreground)
            $0.blendMode = .destinationOut
            $0.stroke(mark, with: .color(.black), style: line(width))
        }
    }

    private func drawZone(_ context: inout GraphicsContext) {
        drawScreen(&context, CGRect(origin: .zero, size: size).insetBy(dx: 0.7, dy: 0.7))
        // 相邻两块之间留一条缝，靠屏幕边的一侧不留。
        let part = share, inner = CGRect(origin: .zero, size: size).insetBy(dx: 3, dy: 3), seam = 0.6
        let block = CGRect(x: inner.minX + part.minX * inner.width + (part.minX > 0 ? seam : 0), y: inner.minY + part.minY * inner.height + (part.minY > 0 ? seam : 0),
                           width: part.width * inner.width - (part.width < 1 ? seam : 0), height: part.height * inner.height - (part.height < 1 ? seam : 0))
        let (x, y) = (middle.x, middle.y)
        let mark = Path {
            switch action {
            case .larger, .smaller:
                $0.move(to: .init(x: x - 4, y: y)); $0.addLine(to: .init(x: x + 4, y: y))
                if action == .larger { $0.move(to: .init(x: x, y: y - 4)); $0.addLine(to: .init(x: x, y: y + 4)) }
            case .maxHeight:
                $0.addLines([.init(x: x - 3, y: y - 4.5), .init(x: x, y: y - 7.5), .init(x: x + 3, y: y - 4.5)])
                $0.addLines([.init(x: x - 3, y: y + 4.5), .init(x: x, y: y + 7.5), .init(x: x + 3, y: y + 4.5)])
                $0.move(to: .init(x: x, y: y - 6.5)); $0.addLine(to: .init(x: x, y: y + 6.5))
            default: break
            }
        }
        drawBlock(&context, block, radius: 1.8, mark: mark, width: action == .maxHeight ? 1.6 : 1.8)
    }
    /// 落点占屏幕的比例。不按格子摆的几项只是示意。
    private var share: CGRect {
        let isPortrait = size.height > size.width
        if let zone = action?.zone(isPortrait: isPortrait) {
            let cols = CGFloat(zone.cols), rows = CGFloat(zone.rows)
            return CGRect(x: CGFloat(zone.col) / cols, y: CGFloat(zone.row) / rows, width: CGFloat(zone.colSpan) / cols, height: CGFloat(zone.rowSpan) / rows)
        }
        // 竖着的图窄，块要宽一些才放得下上面的符号。
        if isPortrait {
            return switch action {
            case .maxHeight: CGRect(x: 0.18, y: 0, width: 0.64, height: 1)
            case .larger: CGRect(x: 0.05, y: 0.12, width: 0.9, height: 0.76)
            case .smaller: CGRect(x: 0.12, y: 0.25, width: 0.76, height: 0.5)
            default: CGRect(x: 0.15, y: 0.28, width: 0.7, height: 0.44)
            }
        }
        return switch action {
        case .maxHeight: CGRect(x: 0.3, y: 0, width: 0.4, height: 1)
        case .larger: CGRect(x: 0.14, y: 0.1, width: 0.72, height: 0.8)
        case .smaller: CGRect(x: 0.24, y: 0.2, width: 0.52, height: 0.6)
        default: CGRect(x: 0.22, y: 0.2, width: 0.56, height: 0.6)
        }
    }
    private func drawRestore(_ context: inout GraphicsContext) {
        drawScreen(&context, CGRect(origin: .zero, size: size).insetBy(dx: 0.7, dy: 0.7), dash: [3, 2.5])
        let (x, y) = (middle.x, middle.y)
        context.stroke(Path {
            $0.addLines([.init(x: x - 3, y: y - 7), .init(x: x - 7, y: y - 3), .init(x: x - 3, y: y + 1)])
            $0.move(to: .init(x: x - 7, y: y - 3)); $0.addLine(to: .init(x: x + 2, y: y - 3))
            $0.addArc(center: .init(x: x + 2, y: y + 1.5), radius: 4.5, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
            $0.addLine(to: .init(x: x - 2, y: y + 6))
        }, with: .foreground, style: line())
    }
    private func drawNone(_ context: inout GraphicsContext) {
        drawScreen(&context, CGRect(origin: .zero, size: size).insetBy(dx: 0.7, dy: 0.7), dash: [3, 2.5])
        let (x, y) = (middle.x, middle.y)
        context.stroke(Path {
            $0.move(to: .init(x: x - 4, y: y - 4)); $0.addLine(to: .init(x: x + 4, y: y + 4))
            $0.move(to: .init(x: x + 4, y: y - 4)); $0.addLine(to: .init(x: x - 4, y: y + 4))
        }, with: .foreground, style: line(1.6))
    }
    private func drawDisplays(_ context: inout GraphicsContext) {
        let isPrevious = action == .previousDisplay, width = (size.width - 4) / 2, height = size.height * 0.72, top = (size.height - height) / 2
        let left = CGRect(x: 0.7, y: top, width: width - 0.7, height: height), right = CGRect(x: size.width - width, y: top, width: width - 0.7, height: height)
        drawScreen(&context, left); drawScreen(&context, right)
        let chosen = isPrevious ? left : right, side: CGFloat = isPrevious ? -1 : 1
        drawBlock(&context, chosen.insetBy(dx: 2.2, dy: 2.2), radius: 1.5, mark: Path {
            $0.addLines([.init(x: chosen.midX - 1.5 * side, y: middle.y - 3), .init(x: chosen.midX + 1.5 * side, y: middle.y), .init(x: chosen.midX - 1.5 * side, y: middle.y + 3)])
        })
    }
}
