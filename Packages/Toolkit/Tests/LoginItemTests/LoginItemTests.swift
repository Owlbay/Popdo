import Foundation
@testable import LoginItem
import ServiceManagement
import Testing
import ToolkitTestSupport
import Words

/// 系统登记的替身。这里绝不能用 `SystemLoginItem()`：那会改用户真实的登录项。
private final class FakeRegistry: LoginRegistry {
    var status: SMAppService.Status
    /// 调用之后系统变成的状态；nil 即不变。
    var next: SMAppService.Status?
    var error: NSError?
    var calls: [String] = []
    init(_ status: SMAppService.Status, next: SMAppService.Status? = nil, error: Int? = nil, domain: String = SMAppServiceErrorDomain) {
        self.status = status; self.next = next
        self.error = error.map { NSError(domain: domain, code: $0) }
    }
    func register() throws { try answer("register") }
    func unregister() throws { try answer("unregister") }
    private func answer(_ call: String) throws {
        calls.append(call)
        if let next { status = next }
        if let error { throw error }
    }
}

@MainActor @Suite struct 登录启动 {
    private func outcome(_ item: any LoginItem, _ on: Bool) -> LoginItemError? {
        do { try item.setEnabled(on); return nil } catch { return error }
    }

    @Test func 系统状态对应到三种状态_没登记过算关() {
        #expect(SystemLoginItem.status(.notRegistered) == .off)
        #expect(SystemLoginItem.status(.notFound) == .off)
        #expect(SystemLoginItem.status(.enabled) == .on)
        #expect(SystemLoginItem.status(.requiresApproval) == .needsApproval)
    }

    @Test func 只有读取时不登记也不注销() {
        let registry = FakeRegistry(.notRegistered), item = SystemLoginItem(registry: registry)
        #expect(item.status == .off && item.isSupported)
        #expect(registry.calls.isEmpty)
    }

    @Test func 状态每次现读_用户在系统设置里改了就跟着变() {
        let registry = FakeRegistry(.enabled), item = SystemLoginItem(registry: registry)
        #expect(item.status == .on)
        registry.status = .requiresApproval
        #expect(item.status == .needsApproval)
        registry.status = .enabled
        #expect(item.status == .on)
    }

    @Test(arguments: [SMAppService.Status.notRegistered, .notFound]) func 打开成功(from: SMAppService.Status) {
        let registry = FakeRegistry(from, next: .enabled), item = SystemLoginItem(registry: registry)
        #expect(outcome(item, true) == nil)
        #expect(item.status == .on && registry.calls == ["register"])
    }

    @Test(arguments: [SMAppService.Status.enabled, .requiresApproval]) func 关闭后系统里不再登记(from: SMAppService.Status) {
        let registry = FakeRegistry(from, next: .notRegistered), item = SystemLoginItem(registry: registry)
        #expect(outcome(item, false) == nil)
        #expect(item.status == .off && registry.calls == ["unregister"])
    }

    @Test func 已经是要的状态就不打扰系统() {
        let on = FakeRegistry(.enabled), off = FakeRegistry(.notRegistered)
        #expect(outcome(SystemLoginItem(registry: on), true) == nil)
        #expect(outcome(SystemLoginItem(registry: off), false) == nil)
        #expect(on.calls.isEmpty && off.calls.isEmpty)
    }

    /// QCK-02：不能反复申请。
    @Test func 系统未允许时再开不重复申请() {
        let registry = FakeRegistry(.requiresApproval), item = SystemLoginItem(registry: registry)
        for _ in 0..<3 { #expect(outcome(item, true) == .denied) }
        #expect(registry.calls.isEmpty)
    }

    /// 系统可能报「被用户拒绝」、报别的错，也可能什么都不报。
    @Test(arguments: [nil, kSMErrorLaunchDeniedByUser, 1]) func 等用户允许时都说系统未允许(code: Int?) {
        let item = SystemLoginItem(registry: FakeRegistry(.notRegistered, next: .requiresApproval, error: code))
        #expect(outcome(item, true) == .denied)
        #expect(item.status == .needsApproval)
    }

    @Test func 被拒绝且没有登记上时也说系统未允许() {
        let item = SystemLoginItem(registry: FakeRegistry(.notRegistered, error: kSMErrorLaunchDeniedByUser))
        #expect(outcome(item, true) == .denied)
        #expect(item.status == .off && item.isSupported)
    }

    @Test func 报错但已经是要的状态算成功() {
        let on = SystemLoginItem(registry: FakeRegistry(.notRegistered, next: .enabled, error: kSMErrorAlreadyRegistered))
        let off = SystemLoginItem(registry: FakeRegistry(.enabled, next: .notRegistered, error: kSMErrorJobNotFound))
        #expect(outcome(on, true) == nil && on.status == .on)
        #expect(outcome(off, false) == nil && off.status == .off)
    }

    @Test func 别的错误带着错误码_状态照系统的() {
        let on = SystemLoginItem(registry: FakeRegistry(.notRegistered, error: kSMErrorInternalFailure))
        let off = SystemLoginItem(registry: FakeRegistry(.enabled, error: kSMErrorServiceUnavailable))
        #expect(outcome(on, true) == .failed(code: kSMErrorInternalFailure) && on.status == .off)
        #expect(outcome(off, false) == .failed(code: kSMErrorServiceUnavailable) && off.status == .on)
        #expect(on.isSupported && off.isSupported)
    }

    @Test func 系统没报错但状态没变也算没设成() {
        #expect(outcome(SystemLoginItem(registry: FakeRegistry(.notRegistered)), true) == .failed(code: 0))
        #expect(outcome(SystemLoginItem(registry: FakeRegistry(.enabled)), false) == .failed(code: 0))
    }

    @Test func 签名不合要求后不再提供() {
        let item = SystemLoginItem(registry: FakeRegistry(.notFound, error: kSMErrorInvalidSignature))
        #expect(outcome(item, true) == .failed(code: kSMErrorInvalidSignature))
        #expect(!item.isSupported)
    }

    /// QCK-02：关闭后不能还留着自启动入口，等用户允许的登记也算。
    @Test func 等用户允许时关闭但仍登记着算没设成() {
        let item = SystemLoginItem(registry: FakeRegistry(.requiresApproval))
        #expect(outcome(item, false) == .failed(code: 0))
        #expect(item.status == .needsApproval)
    }

    /// 登记还在，这一行要是藏了，用户就关不掉了。
    @Test func 关闭时报签名不合要求仍要提供开关() {
        let item = SystemLoginItem(registry: FakeRegistry(.enabled, error: kSMErrorInvalidSignature))
        #expect(outcome(item, false) == .failed(code: kSMErrorInvalidSignature))
        #expect(item.isSupported && item.status == .on)
    }

    @Test func 别的错误域里相同的数字不当成签名或拒绝() {
        for code in [kSMErrorInvalidSignature, kSMErrorLaunchDeniedByUser] {
            let item = SystemLoginItem(registry: FakeRegistry(.notRegistered, error: code, domain: NSPOSIXErrorDomain))
            #expect(outcome(item, true) == .failed(code: code))
            #expect(item.isSupported)
        }
    }

    @Test func 失败的说法() {
        #expect(LoginItemError.denied.text == "系统未允许")
        #expect(LoginItemError.failed(code: 2).text == "没有设成")
    }
    /// 只查这个模块的表接上了；英文怎么写由通审定，不在这里写死。
    @Test func 失败的说法有英文() {
        #expect(Words.text("系统未允许", in: .module, language: .en) != "系统未允许")
        #expect(Words.text("没有设成", in: .module, language: .en) != "没有设成")
    }

    /// 通用页的测试只用替身，它与正式实现不一致时那些测试就白做了。
    @Test func 替身与正式实现的结果相同() {
        let cases: [(FakeLoginItem.Answer, SMAppService.Status?, Int?)] = [
            (.allow, .enabled, nil), (.needsApproval, .requiresApproval, nil),
            (.deny, nil, kSMErrorLaunchDeniedByUser), (.fail(code: 2), nil, 2),
        ]
        let starts: [(LoginItemStatus, SMAppService.Status)] = [(.off, .notRegistered), (.on, .enabled), (.needsApproval, .requiresApproval)]
        for (answer, next, code) in cases {
            for (start, raw) in starts {
                let fake = FakeLoginItem(start), registry = FakeRegistry(raw, next: next, error: code), real = SystemLoginItem(registry: registry)
                fake.answer = answer
                #expect(outcome(fake, true) == outcome(real, true), "\(answer) \(start)")
                #expect(fake.status == real.status && fake.requests.count == registry.calls.count, "\(answer) \(start)")
            }
        }
        for (start, raw) in starts {
            let fake = FakeLoginItem(start), registry = FakeRegistry(raw, next: .notRegistered), real = SystemLoginItem(registry: registry)
            #expect(outcome(fake, false) == outcome(real, false))
            #expect(fake.status == real.status && fake.requests.count == registry.calls.count)
        }
    }
}
