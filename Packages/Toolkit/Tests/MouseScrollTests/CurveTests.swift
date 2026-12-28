import Foundation
@testable import MouseScroll
import ScrollEvents
import Testing

/// 一格：竖向这么多像素、一行；横向默认没有。
private func tick(_ pixels: Double, at seconds: Double = 0, lines: Double? = nil, across: Double = 0, acrossLines: Double = 0) -> ScrollSample {
    ScrollSample(pixels: .init(vertical: pixels, horizontal: across), lines: .init(vertical: lines ?? (pixels < 0 ? -1 : 1), horizontal: acrossLines), seconds: seconds,
                 target: ScrollTarget(pid: 42, bundleID: "test.notes", isKnown: true))
}
/// 装着一条曲线，像滚动线程那样叫它。用类是因为 `#expect` 里不能直接叫会改自己的方法。
private final class Drive {
    var curve: ScrollCurve
    init(speed: Double, duration: Double) { curve = ScrollCurve(speed: speed, duration: duration) }
    /// 一倍速：目标就是像素位移（不小于 40 时）。
    static func plain(_ duration: Double = 0.4) -> Drive { Drive(speed: 1, duration: duration) }
    var vertical: ScrollCurve.Axis { curve.vertical }
    var horizontal: ScrollCurve.Axis { curve.horizontal }
    func add(_ sample: ScrollSample, flip: ScrollAxes = []) -> Bool { curve.add(sample, flip: flip) }
    func step(_ seconds: Double) -> (pixels: ScrollVector, isLast: Bool) { curve.step(seconds) }
    func rest() -> ScrollVector { curve.rest() }
    /// 走到最后一帧，给出每一帧竖向发了多少。走不完算失败。
    func run(_ interval: () -> Double) -> [Double] {
        var out: [Double] = []
        while out.count < 10_000 {
            let step = step(interval())
            out.append(step.pixels.vertical)
            if step.isLast { return out }
        }
        Issue.record("走不完")
        return out
    }
}
private func sum(_ steps: [Double]) -> Double { steps.reduce(0, +) }

/// 规格第 3 节。
@Suite struct 曲线 {
    @Test func 前六帧与规格的表一致() {
        let curve = Drive.plain()
        #expect(curve.add(tick(60)))
        let table: [(x: Double, v: Double, pixels: Double)] = [(58.21, -196.1, 2), (53.97, -300.4, 4), (48.53, -345.1, 5), (42.68, -352.4, 6), (36.90, -337.4, 6), (31.50, -310.1, 6)]
        for row in table {
            let step = curve.step(1 / 60)
            #expect(abs(curve.vertical.x - row.x) < 0.006 && abs(curve.vertical.v - row.v) < 0.06 && step.pixels == .init(vertical: row.pixels) && !step.isLast, "\(curve.vertical)")
        }
    }
    @Test func 三种刷新率的总位移与用时_与规格的表一致() {
        for (rate, frames, milliseconds) in [(60.0, 26, 433.0), (120, 52, 433), (144, 62, 431)] {
            let curve = Drive.plain()
            #expect(curve.add(tick(60)))
            let steps = curve.run { 1 / rate }, time = (Double(steps.count) / rate * 1000).rounded()
            print("\(Int(rate)) Hz：总位移 \(Int(sum(steps)))，用时 \(Int(time)) 毫秒，\(steps.count) 帧")
            #expect(sum(steps) == 60 && steps.count == frames && time == milliseconds)
        }
    }
    @Test(arguments: [0.15, 0.4, 0.8], [40.0, 60, 400]) func 一个像素不丢_用时与刷新率无关(_ duration: Double, _ pixels: Double) {
        var times: [Double] = []
        for rate in [60.0, 120, 144] {
            for sign in [1.0, -1] {
                let curve = Drive.plain(duration)
                #expect(curve.add(tick(pixels * sign)))
                let steps = curve.run { 1 / rate }
                #expect(sum(steps) == pixels * sign && steps.allSatisfy { $0 * sign >= 0 && $0 == $0.rounded() })
                times.append(Double(steps.count) / rate)
            }
        }
        #expect(times.max()! - times.min()! <= 1 / 60 + 1e-9, "\(times)")
        // 每帧长短不一时，只要求总位移一样。
        for rate in [60.0, 120, 144] {
            for _ in 0..<50 {
                let curve = Drive.plain(duration)
                #expect(curve.add(tick(pixels)))
                let steps = curve.run { .random(in: 0.5...1.5) / rate }
                #expect(sum(steps) == pixels && steps.allSatisfy { $0 >= 0 })
            }
        }
    }
    /// 太长的间隔按 0.1 秒算，太短与不是数的按 1/480 秒。
    @Test func 间隔夹住() {
        func after(_ seconds: Double) -> ScrollCurve { let drive = Drive.plain(); _ = drive.add(tick(60)); _ = drive.step(seconds); return drive.curve }
        #expect(after(5) == after(0.1) && after(.infinity) == after(0.1) && after(0) == after(1 / 480) && after(-1) == after(1 / 480) && after(.nan) == after(1 / 480))
        #expect(after(0.1).vertical.x < after(0.05).vertical.x)
    }

    // MARK: 连着拨

    @Test func 每隔十分之一秒一格连拨20格_总位移等于20格之和() {
        let curve = Drive(speed: 1.5, duration: 0.4)
        var sent = 0.0
        for index in 0..<20 {
            #expect(curve.add(tick(40, at: Double(index) / 10)))
            for _ in 0..<6 { let step = curve.step(1 / 60); #expect(step.pixels.vertical >= 0); sent += step.pixels.vertical }
            #expect(sent <= Double(index + 1) * 60)      // 不越过目标
        }
        #expect(sent + sum(curve.run { 1 / 60 }) == 1200)
    }
    /// 刚走起来又来一格，速度接着用，不顿一下。
    @Test func 同方向再来一格_速度保留() {
        let curve = Drive.plain()
        _ = curve.add(tick(60))
        for _ in 0..<4 { _ = curve.step(1 / 60) }
        let before = curve.vertical
        #expect(curve.add(tick(60, at: 1)) && curve.vertical.v == before.v && curve.vertical.x == before.x + 60)
    }
    @Test func 攒到8000为止_超出的不记_仍算接下() {
        let curve = Drive(speed: 4, duration: 0.4)
        var sent = 0.0, taken = 0.0
        for index in 0..<20 {
            let before = curve.vertical.owed
            #expect(curve.add(tick(400, at: Double(index) / 100)))
            taken += curve.vertical.owed - before
            #expect(curve.vertical.x <= ScrollCurve.limit && curve.vertical.owed <= ScrollCurve.limit)
            let step = curve.step(1 / 100)
            #expect(step.pixels.vertical >= 0)
            sent += step.pixels.vertical
        }
        #expect(taken < 20 * 1600 && taken >= ScrollCurve.limit && sent + sum(curve.run { 1 / 60 }) == taken)
        // 一格就超出的也一样。
        let huge = Drive(speed: 4, duration: 0.4)
        #expect(huge.add(tick(1e300)) && huge.vertical.owed == 8000 && huge.add(tick(400, at: 1)) && huge.vertical.owed == 8000)
    }
    @Test func 反方向时旧的一步也不再走() {
        let curve = Drive.plain()
        _ = curve.add(tick(400))
        for _ in 0..<6 { #expect(curve.step(1 / 60).pixels.vertical > 0) }
        #expect(curve.add(tick(-60, at: 1)))
        let steps = curve.run { 1 / 60 }
        #expect(steps.allSatisfy { $0 <= 0 } && sum(steps) == -60)
    }
    /// 换了目标应用时服务会叫它。
    @Test func 清掉以后与新的一样_旧余量一步不剩() {
        let curve = Drive(speed: 1.5, duration: 0.4)
        _ = curve.add(tick(401))
        for _ in 0..<6 { _ = curve.step(1 / 60) }
        curve.curve.clear()
        #expect(curve.vertical == .init() && curve.horizontal == .init() && curve.rest() == .zero && curve.step(1 / 60) == (.zero, true))
        #expect(curve.add(tick(60, at: 1)) && sum(curve.run { 1 / 60 }) == 90)
    }
    @Test func 剩下的一次取完() {
        let curve = Drive.plain()
        var sent = ScrollVector.zero
        #expect(curve.add(tick(-60, across: 41, acrossLines: 1)))
        for _ in 0..<5 { let step = curve.step(1 / 60).pixels; sent.vertical += step.vertical; sent.horizontal += step.horizontal }
        let left = curve.rest()
        #expect(sent.vertical < 0 && left.vertical < 0 && sent.vertical + left.vertical == -60 && sent.horizontal + left.horizontal == 41)
        #expect(curve.rest() == .zero && curve.step(1 / 60) == (.zero, true))
    }

    // MARK: 一格走多远

    /// 目标：倍数、取整、差额留给下一格。
    @Test func 取整的差额留给下一格_换方向作废() {
        let curve = Drive(speed: 1.5, duration: 0.4)
        for (index, owed) in [62.0, 123, 185, 246].enumerated() {      // 每格 61.5
            #expect(curve.add(tick(41, at: Double(index))) && curve.vertical.owed == owed)
        }
        _ = curve.add(tick(41, at: 5))
        #expect(curve.vertical.carry == -0.5 && curve.add(tick(-41, at: 6)) && curve.vertical.owed == 62)
        // 走完一段也留着。
        _ = curve.run { 1 / 60 }
        #expect(curve.vertical.carry == -0.5 && curve.add(tick(-41, at: 7)) && curve.vertical.owed == 61)
    }
    @Test func 反转哪个轴就反哪个轴() {
        for (flip, vertical, horizontal) in [([], 1.0, 1.0), ([.vertical], -1, 1), ([.horizontal], 1, -1), ([.vertical, .horizontal], -1, -1)] as [(ScrollAxes, Double, Double)] {
            let curve = Drive.plain()
            #expect(curve.add(tick(60, across: 50), flip: flip) && curve.rest() == .init(vertical: 60 * vertical, horizontal: 50 * horizontal))
        }
    }
    @Test func 没有像素时一行算10像素() {
        let curve = Drive.plain()
        #expect(curve.add(tick(0, lines: -7)) && curve.rest() == .init(vertical: -70))
    }
    /// 慢滚的头一格系统只给 1 像素。
    @Test func 慢滚的一格抬到40像素() {
        let curve = Drive(speed: 1.5, duration: 0.4)
        #expect(curve.add(tick(1)) && curve.vertical.owed == 60)
        #expect(curve.add(tick(1, at: 0.05)) && curve.vertical.owed == 120)
        #expect(curve.add(tick(1, at: 0.075)) && curve.vertical.owed == 150)      // 隔了一半，只抬一半
        // 不满一行的不抬。
        #expect(curve.add(tick(2, at: 1, lines: 0)) && curve.vertical.owed == 153)
    }
    @Test func 一格拆成8个小事件_不滚过头() {
        let curve = Drive(speed: 1.5, duration: 0.4)
        for index in 0..<8 { #expect(curve.add(tick(1, at: 10 + Double(index) * 0.008))) }
        #expect(curve.vertical.owed <= 130 && curve.vertical.owed >= 60, "\(curve.vertical.owed)")
        // 清掉、换方向，都不当作隔了很久。
        curve.curve.clear()
        #expect(curve.add(tick(-1, at: 10.064)) && curve.vertical.owed == 10)
    }
    @Test func 竖滚带一点横向时_横向不抬_横滚也一样() {
        let curve = Drive(speed: 1, duration: 0.4)
        #expect(curve.add(tick(3, across: 1, acrossLines: 1)) && curve.rest() == .init(vertical: 40, horizontal: 1))
        #expect(curve.add(tick(1, at: 1, across: -3, acrossLines: -1)) && curve.rest() == .init(vertical: 1, horizontal: -40))
    }
    /// 时间倒着走或不是数，只影响抬多少，不会一直卡在不抬上。
    @Test func 时间不对时当作隔了很久() {
        let curve = Drive.plain()
        for seconds in [100, 5, .nan, 5.1, .infinity, 5.2] { #expect(curve.add(tick(1, at: seconds)) && curve.rest().vertical == 40, "\(seconds)") }
    }

    // MARK: 坏值

    @Test func 收不下的一格什么也不改() {
        let curve = Drive.plain()
        _ = curve.add(tick(60))
        let before = curve.curve
        for bad in [tick(.nan), tick(.infinity), tick(60, across: -.infinity), tick(0, lines: .nan), tick(0, lines: 0)] { #expect(!curve.add(bad) && curve.vertical == before.vertical && curve.horizontal == before.horizontal) }
        let fast = Drive(speed: 4, duration: 0.4)
        #expect(!fast.add(tick(1e308)) && fast.rest() == .zero)      // 乘过之后才溢出
    }
    /// 差额把目标抵成零的那一格放行，差额不留，下一格照常。
    @Test func 目标取整为零时不收_差额不留() {
        let curve = Drive(speed: 0.5, duration: 0.4)
        #expect(curve.add(tick(1, lines: 0)) && curve.vertical.owed == 1 && curve.vertical.carry == -0.5)
        #expect(!curve.add(tick(1, at: 1, lines: 0)) && curve.vertical.owed == 1 && curve.vertical.carry == 0)
        #expect(curve.add(tick(1, at: 2, lines: 0)) && curve.vertical.owed == 2)
    }
    /// 设置里存成什么样，拨一格都走得动、走得完。
    @Test(arguments: ["0", "-3", "1e9", "-1e9", #""快""#, "null", "true", "[]"]) func 存坏的速度与时长_照样走得完(_ value: String) throws {
        for json in [#"{"smooths": true, "speed": \#(value), "duration": \#(value)}"#, #"{"smooths": true, "speed": \#(value)}"#, #"{"smooths": true, "duration": \#(value)}"#] {
            let settings = try JSONDecoder().decode(MouseScrollSettings.self, from: Data(json.utf8))
            #expect((0.5...4).contains(settings.speed) && (0.15...0.8).contains(settings.duration))
            var glide = ScrollRules(settings).policy.glide, sent = 0.0, count = 0
            let isTaken = glide.add(tick(1), flip: [])
            #expect(isTaken)
            while count < 1000 { let step = glide.step(1 / 60); sent += step.pixels.vertical; count += 1; if step.isLast { break } }
            #expect(sent >= 20 && sent <= 160 && count < 120)
        }
    }
    /// 不信任调用方：没经过读设置那一步的坏值也夹住。
    @Test(arguments: [0, -1, .nan, .infinity, -.infinity, 1e9] as [Double]) func 直接给的坏值也夹住(_ value: Double) {
        let curve = Drive(speed: value, duration: value)
        #expect(curve.add(tick(1)))
        let steps = curve.run { 1 / 60 }
        #expect(sum(steps) >= 20 && sum(steps) <= 160 && steps.count < 120)
        #expect(value.isFinite || ScrollCurve(speed: value, duration: value) == ScrollCurve(speed: 1.5, duration: 0.4))
    }
}
