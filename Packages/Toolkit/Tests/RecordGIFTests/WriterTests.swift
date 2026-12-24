import Contracts
import Foundation
@testable import RecordGIF
import Testing

@Suite struct 动图编码器 {
    private static let red: UInt32 = 0xE0_2020, green: UInt32 = 0x20_C040, blue: UInt32 = 0x20_40E0

    @Test func 逐像素对得上_帧数_延时_循环() throws {
        let frames = (0..<4).map { step in Material.pixels(20, 10) { x, y in x / 5 == step ? (y < 5 ? Self.red : Self.green) : Self.blue } }
        let gif = try #require(Decoded(try Material.gif(20, 10, frames, delay: 7)))
        #expect((gif.width, gif.height, gif.count) == (20, 10, 4) && gif.delays == [0.07, 0.07, 0.07, 0.07] && gif.loops == 0)
        for index in 0..<4 { #expect(gif.pixels(index) == frames[index].map { $0 & 0xFF_FFFF }) }
    }
    @Test func 只放一次就不写循环() throws {
        let gif = try #require(Decoded(try Material.gif(4, 4, [Material.pixels(4, 4) { _, _ in Self.red }], loops: false)))
        #expect(gif.loops == nil && gif.count == 1)
    }
    /// 码长从 9 位长到 12 位、表满了重来，都要走到。
    @Test(arguments: [(1, 1), (64, 64), (97, 301), (400, 300)]) func 杂乱的画面也对得上(size: (Int, Int)) throws {
        var seed: UInt32 = 7
        func next() -> UInt32 { seed = seed &* 1_664_525 &+ 1_013_904_223; return seed >> 16 }
        // 至多 255 种颜色，一种都不丢，才能逐像素比。
        let colors: [UInt32] = (0..<255).map { index in
            let red = UInt32(index / 64 * 8 + 4), green = UInt32(index / 8 % 8 * 8 + 4), blue = UInt32(index % 8 * 8 + 4)
            return red << 16 | green << 8 | blue
        }
        let frames = (0..<3).map { _ in Material.pixels(size.0, size.1) { _, _ in colors[Int(next() % 255)] } }
        let gif = try #require(Decoded(try Material.gif(size.0, size.1, frames)))
        for index in 0..<3 { #expect(gif.pixels(index) == frames[index].map { $0 & 0xFF_FFFF }) }
    }
    /// 有长有短的重复，串才长得起来。
    @Test func 大片重复的画面也对得上() throws {
        let frames = (0..<3).map { step in Material.pixels(640, 400) { x, y in (x / 7 + y / 13 + step) % 5 == 0 ? Self.red : (x * y) % 11 == 0 ? Self.green : Self.blue } }
        let gif = try #require(Decoded(try Material.gif(640, 400, frames)))
        for index in 0..<3 { #expect(gif.pixels(index) == frames[index].map { $0 & 0xFF_FFFF }) }
    }
    @Test func 没变的不再写_帧数不少() throws {
        let still = Material.pixels(300, 200) { x, y in x * y % 7 == 0 ? Self.red : Self.blue }
        var moved = still
        for y in 90..<95 { for x in 100..<110 { moved[y * 300 + x] = 0xFF00_0000 | Self.green } }
        let one = try Material.gif(300, 200, [still, moved]).count, many = try Material.gif(300, 200, [still, moved] + Array(repeating: moved, count: 50))
        let gif = try #require(Decoded(many))
        #expect(gif.count == 52 && many.count - one < 50 * 40)   // 一帧只剩几十个字节
        #expect(gif.pixels(51) == moved.map { $0 & 0xFF_FFFF })
        let changed = try Material.gif(300, 200, [still, moved]).count - Material.gif(300, 200, [still]).count
        #expect(changed < 150)   // 只写变了的 10 × 5
    }
    @Test func 改回原来的颜色也看得见() throws {
        let a = Material.pixels(8, 8) { _, _ in Self.red }, b = Material.pixels(8, 8) { x, _ in x < 4 ? Self.green : Self.red }
        let gif = try #require(Decoded(try Material.gif(8, 8, [a, b, a])))
        #expect(gif.pixels(2) == a.map { $0 & 0xFF_FFFF })
    }
    @Test func 写不进去就停下() throws {
        struct Full: Error {}
        let pixels = Material.pixels(8, 8) { _, _ in Self.red }
        var census = GIFPalette.Census()
        pixels.withUnsafeBufferPointer { census.add($0.baseAddress!, count: 64) }
        #expect(throws: Full.self) { _ = try GIFWriter(width: 8, height: 8, palette: GIFPalette(census), delay: 10, loops: true) { _ in throw Full() } }
    }

    // MARK: 调色板

    private func palette(_ pixels: [UInt32]) -> GIFPalette {
        var census = GIFPalette.Census()
        pixels.withUnsafeBufferPointer { census.add($0.baseAddress!, count: pixels.count) }
        return GIFPalette(census)
    }
    @Test func 颜色少时一个不差() {
        let palette = palette([Self.red, Self.green, Self.blue, Self.red])
        #expect(Set(palette.colors) == [Self.red, Self.green, Self.blue])
    }
    @Test func 至多255色_占地很小的颜色也有自己的一格() {
        let shades = Material.pixels(512, 256) { x, y in UInt32(x / 2) << 16 | UInt32(y) << 8 | 0x80 }
        let palette = palette(shades + Array(repeating: 0xFF_FF00FF, count: 200))
        #expect(palette.colors.count == 255)
        #expect(palette.colors.contains { let gap = abs(Int($0 >> 16 & 0xFF) - 255) + Int($0 >> 8 & 0xFF) + abs(Int($0 & 0xFF) - 255); return gap < 24 })
    }
    @Test func 抽样时没见过的取最近的() {
        var palette = palette([0x00_0000, 0xFF_FFFF, 0xFF_0000])
        let colors = palette.colors
        let found = palette.withLookup { index in [0x10_1010, 0xE8_F0F0, 0xD0_2010, 0xD0_2010].map { colors[Int(index($0))] } }
        #expect(found == [0x00_0000, 0xFF_FFFF, 0xFF_0000, 0xFF_0000])
    }
}
