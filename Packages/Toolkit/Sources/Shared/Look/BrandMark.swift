import AppKit

/// 品牌图形：字母 P，碗里一个圆点。数值与 `AppIcon.icon` 同一套比例。
public enum BrandMark {
    /// 待命。模板图，颜色随所在的地方。`size` 是画布边长，图形四周自带留白；菜单栏用 18。
    public static func template(size: CGFloat) -> NSImage {
        let image = draw(size) { mark in
            NSColor.mask.set()
            mark.stem.stroke()
            mark.dot.fill()
        }
        image.isTemplate = true
        return image
    }
    /// 需要处理：P 不变，点换成三角。带颜色所以不是模板图，两种颜色都由使用方按菜单栏的深浅给。
    public static func attention(size: CGFloat, stem: NSColor, triangle: NSColor) -> NSImage {
        draw(size) { mark in
            stem.set()
            mark.stem.stroke()
            triangle.set()
            mark.triangle.fill()
            mark.triangle.stroke()
        }
    }

    /// 正在录：P 不变，点换成红色。同样不是模板图，颜色由使用方给。
    public static func recording(size: CGFloat, stem: NSColor, dot: NSColor) -> NSImage {
        draw(size) { mark in
            stem.set()
            mark.stem.stroke()
            dot.setFill()
            mark.dot.fill()
        }
    }
    /// 录制暂停：图形照旧，右边加一对竖线。模板图，按 18 点的画布比图形宽 15 点。
    public static func paused(size: CGFloat) -> NSImage {
        let image = draw(size, width: 44) { mark in
            NSColor.mask.set()
            mark.stem.stroke()
            mark.dot.fill()
            mark.pause.stroke()
        }
        image.isTemplate = true
        return image
    }

    /// 24 格画布，左上为原点。
    private struct Shapes {
        let stem = NSBezierPath(), dot = NSBezierPath(ovalIn: CGRect(x: 8.9, y: 6.4, width: 6.2, height: 6.2))
        let triangle = NSBezierPath(), pause = NSBezierPath()
        init() {
            // 从竖的底端往上，绕碗一圈，停在碗底，不与竖相接。画布是翻转的，角度增大即顺时针。
            stem.move(to: CGPoint(x: 5.8, y: 20.6))
            stem.appendArc(withCenter: CGPoint(x: 12, y: 9.5), radius: 6.2, startAngle: 180, endAngle: 450)
            stem.lineWidth = 3
            stem.lineCapStyle = .round
            triangle.move(to: CGPoint(x: 12, y: 7.1))
            triangle.line(to: CGPoint(x: 14.5, y: 11.3))
            triangle.line(to: CGPoint(x: 9.5, y: 11.3))
            triangle.close()
            triangle.lineWidth = 1.4
            triangle.lineJoinStyle = .round
            for x in [34.7, 41.3] as [CGFloat] {
                pause.move(to: CGPoint(x: x, y: 6))
                pause.line(to: CGPoint(x: x, y: 18))
            }
            pause.lineWidth = 3.2
            pause.lineCapStyle = .round
        }
    }
    /// - Parameter width: 画布宽多少格，高总是 24 格。
    private static func draw(_ size: CGFloat, width: CGFloat = 24, _ paint: @escaping (Shapes) -> Void) -> NSImage {
        NSImage(size: CGSize(width: size * width / 24, height: size), flipped: true) { _ in
            NSGraphicsContext.current?.cgContext.scaleBy(x: size / 24, y: size / 24)
            paint(Shapes())
            return true
        }
    }
}
