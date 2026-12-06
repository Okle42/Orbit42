import XCTest
@testable import Orbit42

/// 12-06 ①：已允許（enabled）但 launchd 沒載入才重新 register；5 分鐘內不重踢
final class CoolGuardLoadTests: XCTestCase {
    func testReRegisterOnlyWhenEnabledButNotLoaded() {
        XCTAssertTrue(CoolGuardService.shouldReRegister(enabled: true, loaded: false, sinceLastKick: .infinity))
        XCTAssertFalse(CoolGuardService.shouldReRegister(enabled: true, loaded: true, sinceLastKick: .infinity))
        XCTAssertFalse(CoolGuardService.shouldReRegister(enabled: false, loaded: false, sinceLastKick: .infinity))
    }
    func testNoRepeatKickWithinFiveMinutes() {
        XCTAssertFalse(CoolGuardService.shouldReRegister(enabled: true, loaded: false, sinceLastKick: 120))
        XCTAssertTrue(CoolGuardService.shouldReRegister(enabled: true, loaded: false, sinceLastKick: 300))
    }
}
