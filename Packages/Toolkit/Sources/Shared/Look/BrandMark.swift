import AppKit

/// 品牌图形：一横一点。
public enum BrandMark {
    /// 待命。模板图，颜色随所在的地方。`size` 是画布边长，图形四周自带留白；菜单栏用 18。
    public static func template(size: CGFloat) -> NSImage {
        let image = draw(size) { mark in
            NSColor.black.setFill()
            mark.bar.fill()
            mark.dot.fill()
        }
        image.isTemplate = true
        return image
    }
    /// 需要处理：横不变，点换成三角。带颜色所以不是模板图，两种颜色都由使用方按菜单栏的深浅给。
    public static func attention(size: CGFloat, bar: NSColor, triangle: NSColor) -> NSImage {
        draw(size) { mark in
            bar.setFill()
            mark.bar.fill()
            triangle.set()
            mark.triangle.fill()
            mark.triangle.stroke()
        }
    }

    /// 24 格画布，左上为原点。
    private struct Shapes {
        let bar = NSBezierPath(roundedRect: CGRect(x: 2.7, y: 5.7, width: 18.6, height: 3.6), xRadius: 1.8, yRadius: 1.8)
        let dot = NSBezierPath(ovalIn: CGRect(x: 8.3, y: 12.5, width: 7.4, height: 7.4))
        let triangle = NSBezierPath()
        init() {
            triangle.move(to: CGPoint(x: 12, y: 13.4))
            triangle.line(to: CGPoint(x: 15.6, y: 19.4))
            triangle.line(to: CGPoint(x: 8.4, y: 19.4))
            triangle.close()
            triangle.lineWidth = 1.8
            triangle.lineJoinStyle = .round
        }
    }
    private static func draw(_ size: CGFloat, _ paint: @escaping (Shapes) -> Void) -> NSImage {
        NSImage(size: CGSize(width: size, height: size), flipped: true) { _ in
            NSGraphicsContext.current?.cgContext.scaleBy(x: size / 24, y: size / 24)
            paint(Shapes())
            return true
        }
    }
}
