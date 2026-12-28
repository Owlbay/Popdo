import Foundation
import ScrollEvents

/// 一格怎么变成一串小步（规格第 3 节）：临界阻尼的弹簧，先快后慢，不回弹，与帧率无关。
/// 纯值，只看传进来的数，不读时钟、不碰系统。由滚动线程持有。
struct ScrollCurve: ScrollGlide, Equatable {
    /// 慢滚的头一格系统只给 1 像素，分成小步看起来像没动，所以抬到这么多。
    /// 两格隔不到 `spacing` 秒时按比例减：高分辨率滚轮把一格拆成一串小事件，个个都抬就滚过头了。
    private static let least = 40.0, spacing = 0.05
    /// 每个轴最多攒这么多像素，超出的不记。
    static let limit = 8000.0

    /// 一个轴。各项都按正在走的方向为正，`sign` 是那个方向。
    struct Axis: Equatable {
        var sign = 1.0
        /// 剩余距离，与它对时间的变化率（走动时为负）。
        var x = 0.0, v = 0.0
        /// 还没发出去的整数像素。它与 `x` 的差就是小数的账。
        var owed = 0.0
        /// 目标取整剩下的差额，留给下一格。
        var carry = 0.0

        /// - Returns: 这一格的目标，整数像素；不是有限数时为 nil，这时不要再用这份值。
        mutating func add(_ pixels: Double, least: Double, speed: Double) -> Double? {
            guard pixels != 0 else { return 0 }
            let direction = pixels < 0 ? -1.0 : 1.0
            if direction != sign { self = Axis(sign: direction) }
            let exact = max(abs(pixels), least) * speed + carry, target = exact.rounded()
            guard target.isFinite else { return nil }
            carry = exact - target
            let taken = min(target, max(0, (ScrollCurve.limit - max(x, owed)).rounded(.down)))
            x += taken; owed += taken
            return target
        }
        mutating func step(_ dt: Double, _ omega: Double) -> Double {
            guard x > 0 else { return 0 }
            let c = v + omega * x, decay = exp(-omega * dt)
            x = (x + c * dt) * decay; v = (v - omega * c * dt) * decay
            if x < 0.5 { return rest() }
            let out = min(max(0, (owed - x).rounded()), owed)
            owed -= out
            return sign * out
        }
        /// 剩下的一次给完；取整的差额仍留给下一格。
        mutating func rest() -> Double { defer { x = 0; v = 0; owed = 0 }; return sign * owed }
    }

    private(set) var vertical = Axis(), horizontal = Axis()
    /// 上一格的时间。它不是余量，清余量时不动：密集的小事件换了方向或换了应用仍是密集的。
    private var last: Double?
    private let speed: Double, omega: Double

    /// 范围外的夹回来，不是有限数的用默认值，不信任调用方。
    init(speed: Double, duration: Double) {
        self.speed = MouseScrollSettings.fit(speed: speed)
        omega = 6.4 / MouseScrollSettings.fit(duration: duration)
    }

    mutating func add(_ sample: ScrollSample, flip: ScrollAxes) -> Bool {
        // 没有上一格、时间倒着走或不是数的，当作隔了很久。
        let gap = last.map { sample.seconds - $0 } ?? .infinity, share = gap >= 0 ? min(1, gap / Self.spacing) : 1
        if sample.seconds.isFinite { last = sample.seconds }
        let down = Self.pixels(sample.pixels.vertical, sample.lines.vertical), across = Self.pixels(sample.pixels.horizontal, sample.lines.horizontal), isDown = abs(down) >= abs(across)
        // 只抬位移大的那个轴，而且它至少有一行：竖滚带一点横向的，横向不抬。
        func least(_ isMain: Bool, _ lines: Double) -> Double { isMain && abs(lines) >= 1 ? Self.least * share : 0 }
        // 算在副本上，两个轴都成了才换上。
        var v = vertical, h = horizontal
        guard let first = v.add(flip.contains(.vertical) ? -down : down, least: least(isDown, sample.lines.vertical), speed: speed),
              let second = h.add(flip.contains(.horizontal) ? -across : across, least: least(!isDown, sample.lines.horizontal), speed: speed) else { return false }
        guard first != 0 || second != 0 else {
            vertical.carry = 0; horizontal.carry = 0   // 这一格原样放行，差额也不留，否则下一格又会被它抵成零
            return false
        }
        vertical = v; horizontal = h
        return true
    }
    /// 只有行、没有像素的，一行算 10 像素。
    private static func pixels(_ pixels: Double, _ lines: Double) -> Double { pixels == 0 ? lines * 10 : pixels }
    mutating func step(_ seconds: Double) -> (pixels: ScrollVector, isLast: Bool) {
        let dt = min(max(1 / 480, seconds), 0.1)
        let out = ScrollVector(vertical: vertical.step(dt, omega), horizontal: horizontal.step(dt, omega))
        return (out, vertical.x == 0 && horizontal.x == 0)
    }
    mutating func rest() -> ScrollVector { defer { clear() }; return ScrollVector(vertical: vertical.rest(), horizontal: horizontal.rest()) }
    mutating func clear() { vertical = Axis(); horizontal = Axis() }
}
