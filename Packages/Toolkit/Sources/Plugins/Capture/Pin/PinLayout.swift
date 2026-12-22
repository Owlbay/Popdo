import AppKit
import Contracts

/// 一块屏幕在 AppKit 全局坐标（左下原点）里的位置。
package struct PinScreen: Equatable {
    package var id: CGDirectDisplayID, scale: CGFloat
    package var frame: CGRect
    /// 去掉菜单栏与程序坞。
    package var visible: CGRect
    package init(id: CGDirectDisplayID, scale: CGFloat, frame: CGRect, visible: CGRect) {
        self.id = id; self.scale = scale; self.frame = frame; self.visible = visible
    }
    func matches(_ display: ScreenTarget.Display) -> Bool {
        id == display.id && Int(frame.width * scale) == display.pixelWidth && Int(frame.height * scale) == display.pixelHeight
    }
}

/// 贴图从系统读取的几样东西，测试换成假屏幕和假指针。
@MainActor package struct PinEnvironment {
    package var screens: () -> [PinScreen]
    package var pointer: () -> CGPoint
    package init(screens: @escaping () -> [PinScreen], pointer: @escaping () -> CGPoint) { self.screens = screens; self.pointer = pointer }

    package static let system = PinEnvironment(screens: {
        NSScreen.screens.compactMap { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map {
                PinScreen(id: $0.uint32Value, scale: screen.backingScaleFactor, frame: screen.frame, visible: screen.visibleFrame)
            }
        }
    }, pointer: { NSEvent.mouseLocation })
}

/// 摆放与缩放的计算，不碰窗口。
package enum PinLayout {
    static let gap: CGFloat = 12
    /// 露出这么多就还抓得到。
    static let reach: CGFloat = 40

    /// 放得进 limit 的倍数，不放大。
    static func fit(_ size: CGSize, within limit: CGSize) -> CGFloat {
        min(1, limit.width / size.width, limit.height / size.height)
    }
    static func clamp(_ frame: CGRect, in area: CGRect) -> CGRect {
        CGRect(x: max(area.minX, min(frame.minX, area.maxX - frame.width)),
               y: min(max(frame.minY, area.minY), area.maxY - frame.height), width: frame.width, height: frame.height)
    }
    /// 截图里的一块区域（像素，左上原点）对应的位置。
    static func frame(of region: CGRect, on screen: PinScreen) -> CGRect {
        CGRect(x: screen.frame.minX + region.minX / screen.scale, y: screen.frame.maxY - region.maxY / screen.scale,
               width: region.width / screen.scale, height: region.height / screen.scale)
    }

    /// 新贴图的位置：第一张居中，之后并排放在已有贴图旁边，都放不下才错开叠放。
    /// - Parameter others: 同一块屏上看得见的贴图，由后到前。
    static func place(_ size: CGSize, in area: CGRect, beside others: [CGRect]) -> CGRect {
        guard let front = others.last else {
            return clamp(CGRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(), width: size.width, height: size.height), in: area)
        }
        for near in others.reversed() {
            let top = near.maxY - size.height
            let corners = [CGPoint(x: near.maxX + gap, y: top), CGPoint(x: near.minX - gap - size.width, y: top),
                           CGPoint(x: near.minX, y: near.minY - gap - size.height), CGPoint(x: near.minX, y: near.maxY + gap)]
            for corner in corners {
                let frame = CGRect(origin: corner, size: size)
                if area.contains(frame), !others.contains(where: { $0.intersects(frame) }) { return frame }
            }
        }
        let stacked = CGRect(x: front.minX + 24, y: front.maxY - 24 - size.height, width: size.width, height: size.height)
        return area.contains(stacked) ? stacked : CGRect(x: area.minX, y: area.maxY - size.height, width: size.width, height: size.height)
    }

    static func isReachable(_ frame: CGRect, in areas: [CGRect], share: CGFloat = 0) -> Bool {
        areas.contains { area in
            let seen = area.intersection(frame)
            return !seen.isNull && seen.width >= max(min(reach, frame.width), share * min(frame.width, area.width))
                && seen.height >= max(min(reach, frame.height), share * min(frame.height, area.height))
        }
    }
    /// 各屏加起来露出的面积。
    static func seen(_ frame: CGRect, in areas: [CGRect]) -> CGFloat {
        areas.reduce(0) { sum, area in let seen = area.intersection(frame); return seen.isNull ? sum : sum + seen.width * seen.height }
    }

    /// 够不着时收回最近的屏幕；够得着则原样返回。
    /// - Parameter share: 还要求露出多少比例。平时为 0，用户可以故意把贴图推出屏幕大半；屏幕变化后用 0.5，免得只剩一条边。
    /// - Parameter shrinking: 太大时等比缩到放得下；否则只移动，露出左上角。
    static func rescued(_ frame: CGRect, in areas: [CGRect], share: CGFloat = 0, shrinking: Bool = true) -> CGRect {
        func distance(_ area: CGRect) -> CGFloat {
            hypot(max(area.minX - frame.midX, 0, frame.midX - area.maxX), max(area.minY - frame.midY, 0, frame.midY - area.maxY))
        }
        guard !isReachable(frame, in: areas, share: share), let home = areas.min(by: { distance($0) < distance($1) }) else { return frame }
        let zoom = shrinking ? fit(frame.size, within: home.size) : 1
        return clamp(CGRect(x: frame.minX, y: frame.minY, width: frame.width * zoom, height: frame.height * zoom), in: home)
    }

    /// 改成新尺寸，anchor 指着的那一点内容不动。
    static func scaled(_ frame: CGRect, to size: CGSize, around anchor: CGPoint) -> CGRect {
        CGRect(x: anchor.x - (anchor.x - frame.minX) / frame.width * size.width,
               y: anchor.y - (anchor.y - frame.minY) / frame.height * size.height, width: size.width, height: size.height)
    }
}
