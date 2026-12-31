import ApplicationServices
import Contracts
import Testing
@testable import WindowsLayout

/// 真实实现里不碰窗口就能核对的部分：取值换算、错误归类、查不到时不猜。
@Suite struct 真实窗口的换算 {
    @Test func 错误归成四类() {
        #expect(throws: Never.self) { try AXWindowSystem.check(.success) }
        #expect(throws: WindowFault.untrusted) { try AXWindowSystem.check(.apiDisabled) }
        #expect(throws: WindowFault.unresponsive) { try AXWindowSystem.check(.cannotComplete) }
        for error in [AXError.invalidUIElement, .attributeUnsupported, .noValue, .failure] { #expect(throws: WindowFault.notFound) { try AXWindowSystem.check(error) } }
    }
    /// 没等到回应不等于大小固定；对方没有实现这一项才当作不可写，窗口仍能移动。
    @Test func 能不能改大小_超时不算固定_没实现算固定() throws {
        #expect(throws: WindowFault.unresponsive) { try AXWindowSystem.isSettable(.cannotComplete, false) }
        #expect(throws: WindowFault.untrusted) { try AXWindowSystem.isSettable(.apiDisabled, false) }
        for error in [AXError.attributeUnsupported, .noValue, .notImplemented, .failure] { #expect(try !AXWindowSystem.isSettable(error, true)) }
        #expect(try AXWindowSystem.isSettable(.success, true) && !AXWindowSystem.isSettable(.success, false))
    }
    @Test func 坐标与尺寸来回换算_类型不对给空() throws {
        let point = CGPoint(x: -120, y: 33.5), size = CGSize(width: 708, height: 854)
        let packedPoint = try #require(AXWindowSystem.value(point)), packedSize = try #require(AXWindowSystem.value(size))
        #expect(AXWindowSystem.point(packedPoint) == point && AXWindowSystem.size(packedSize) == size)
        #expect(AXWindowSystem.point(packedSize) == nil && AXWindowSystem.size(packedPoint) == nil && AXWindowSystem.point("文字" as CFString) == nil)
    }
    @Test func 不存在的窗口查不到() {
        let gone = ScreenTarget.Window(number: 4_000_000_000, processID: 1), system = AXWindowSystem()
        #expect(system.info(gone) == nil && system.existing([gone]).isEmpty && system.existing([]).isEmpty)
    }
    /// 没动过系统的平铺开关就没有存值，那时它开着。
    @Test @MainActor func 系统平铺_没有存值算开着() {
        #expect(SystemApps.tiles(nil) && SystemApps.tiles(kCFBooleanTrue) && SystemApps.tiles(1 as CFNumber) && !SystemApps.tiles(kCFBooleanFalse) && !SystemApps.tiles(0 as CFNumber))
    }
}
