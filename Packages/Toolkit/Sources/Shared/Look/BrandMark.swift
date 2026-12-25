import AppKit

/// 品牌图形：斜的粗 p，状态标记放在右下角的空处。字形比例与 `AppIcon.icon` 相同，这里不裁切、不带颗粒。
public enum BrandMark {
    /// 待命。模板图，颜色随所在的地方。`size` 是画布边长，图形四周自带留白；菜单栏用 18。
    public static func template(size: CGFloat) -> NSImage {
        let image = draw(size) { mark in
            NSColor.mask.set()
            mark.letter.fill()
        }
        image.isTemplate = true
        return image
    }
    /// 需要处理：右下角加三角。带颜色所以不是模板图，两种颜色都由使用方按菜单栏的深浅给。
    public static func attention(size: CGFloat, letter: NSColor, triangle: NSColor) -> NSImage {
        draw(size) { mark in
            letter.set()
            mark.letter.fill()
            triangle.set()
            mark.triangle.fill()
            mark.triangle.stroke()
        }
    }

    /// 正在录：右下角加圆点。同样不是模板图，颜色由使用方给。
    public static func recording(size: CGFloat, letter: NSColor, dot: NSColor) -> NSImage {
        draw(size) { mark in
            letter.set()
            mark.letter.fill()
            dot.setFill()
            mark.dot.fill()
        }
    }
    /// 录制暂停：图形照旧，右边加一对竖线。模板图，按 18 点的画布比图形宽 15 点。
    public static func paused(size: CGFloat) -> NSImage {
        let image = draw(size, width: 44) { mark in
            NSColor.mask.set()
            mark.letter.fill()
            mark.pause.stroke()
        }
        image.isTemplate = true
        return image
    }

    /// 24 格画布，左上为原点。
    private struct Shapes {
        let letter = Shapes.p(), dot = NSBezierPath(ovalIn: CGRect(x: 15.2, y: 16.2, width: 6.6, height: 6.6))
        let triangle = NSBezierPath(), pause = NSBezierPath()
        init() {
            triangle.move(to: CGPoint(x: 18.5, y: 16.9))
            triangle.line(to: CGPoint(x: 21.8, y: 22.1))
            triangle.line(to: CGPoint(x: 15.2, y: 22.1))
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
        /// 竖右倾 17 度，左缘与碗相切；左上角补平，碗顶连到竖的顶端。
        private static func p() -> NSBezierPath {
            let center = CGPoint(x: 14, y: 9), radius: CGFloat = 6.3, hole: CGFloat = 2.9, stem: CGFloat = 3.2, bottom: CGFloat = 12.3
            func edge(_ y: CGFloat, _ inset: CGFloat = 0) -> CGPoint {   // 竖的左缘往里 inset 处，y 从碗心往下算
                CGPoint(x: center.x + (inset - radius - y * 0.2924) / 0.9563, y: center.y + y)
            }
            func circle(_ r: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2), transform: nil) }
            func polygon(_ points: [CGPoint]) -> CGPath {
                let path = CGMutablePath()
                path.addLines(between: points)
                path.closeSubpath()
                return path
            }
            let upright = polygon([edge(-radius), edge(-radius, stem), edge(bottom, stem), edge(bottom)])
            let corner = polygon([edge(-radius), CGPoint(x: center.x, y: center.y - radius), CGPoint(x: center.x, y: center.y - 4), edge(-4)])
            return NSBezierPath(cgPath: circle(radius).union(upright).union(corner).subtracting(circle(hole)))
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
