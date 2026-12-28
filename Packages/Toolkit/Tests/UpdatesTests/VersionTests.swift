import Foundation
import Testing
@testable import Updates

@Suite struct 版本号 {
    @Test func 逐段按数字比() throws {
        let sorted = try ["0.2.0", "0.2.1", "0.9.0", "0.10.0", "0.10.2", "0.10.10", "1.0.0", "2.0.0", "10.0.0"].map { try #require(AppVersion($0)) }
        #expect(sorted.shuffled().sorted() == sorted)
        #expect(sorted[3] > sorted[2] && !(sorted[0] < sorted[0]))
    }
    @Test func 只认规矩的三段_写回去一字不差() {
        for text in ["0.2.0", "0.10.0", "12.0.345"] { #expect(AppVersion(text)?.description == text) }
        for text in ["", "1", "1.2", "1.2.3.4", "1..3", "1.2.", ".1.2", "01.2.3", "1.2.3-beta", "v1.2.3", "+1.2.3", "-1.2.3", "1.2.３", " 1.2.3", "1.2.3\n", "1.2.99999999999999999999"] {
            #expect(AppVersion(text) == nil, "\(text)")
        }
    }
    @Test func 标签带不带v都认() {
        #expect(AppVersion(tag: "v0.3.0") == AppVersion("0.3.0") && AppVersion(tag: "0.3.0") == AppVersion("0.3.0"))
        for tag in ["vv0.3.0", "V0.3.0", "v0.3", "nightly", "v"] { #expect(AppVersion(tag: tag) == nil, "\(tag)") }
    }
    @Test func 系统版本可以少写几段() throws {
        let system = try #require(SystemVersion("15.0"))
        #expect(SystemVersion("15") == system && SystemVersion("15.0.0") == system && system.description == "15.0")
        #expect(SystemVersion("15.4.1")?.description == "15.4.1")
        #expect(try system < #require(SystemVersion("15.0.1")) && #require(SystemVersion("9.9")) < system)
        #expect(SystemVersion(OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)) == system)
        for text in ["", "15.", "15.0.0.0", "macOS 15"] { #expect(SystemVersion(text) == nil, "\(text)") }
    }
}
