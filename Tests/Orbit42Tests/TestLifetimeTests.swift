import XCTest
@testable import Orbit42

/// 11-30 T1130011443：測試實例一定有存活上限，正式 App 不受影響
final class TestLifetimeTests: XCTestCase {
    func testLimit() {
        XCTAssertNil(TestLifetime.limit([:], test: false), "正式 App 不設上限")
        XCTAssertNil(TestLifetime.limit(["ORBIT_TEST_MAX_SEC": "5"], test: false), "正式 App 帶了變數也不理")
        XCTAssertEqual(TestLifetime.limit([:], test: true), 600, "測試預設 10 分鐘")
        XCTAssertEqual(TestLifetime.limit(["ORBIT_TEST_MAX_SEC": "30"], test: true), 30)
        XCTAssertNil(TestLifetime.limit(["ORBIT_TEST_MAX_SEC": "0"], test: true), "0＝不限")
        XCTAssertEqual(TestLifetime.limit(["ORBIT_TEST_MAX_SEC": "abc"], test: true), 600, "看不懂照預設，不會變成不限")
        XCTAssertEqual(TestLifetime.limit(["ORBIT_TEST_MAX_SEC": "-3"], test: true), 600)
    }
}
