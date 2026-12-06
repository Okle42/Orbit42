import XCTest
@testable import Orbit42

/// 12-06 ②：看不到（被遮、縮小、螢幕關、App 隱藏）就停畫；Intel 當低階降幀，可用 ORBIT_LOW_GPU 強制
final class SpherePaintTests: XCTestCase {
    func testPaintOnlyWhenSeen() {
        XCTAssertTrue(SpherePaint.shouldPaint(visible: true, miniaturized: false, screensAsleep: false, appHidden: false))
        XCTAssertFalse(SpherePaint.shouldPaint(visible: false, miniaturized: false, screensAsleep: false, appHidden: false))
        XCTAssertFalse(SpherePaint.shouldPaint(visible: true, miniaturized: true, screensAsleep: false, appHidden: false))
        XCTAssertFalse(SpherePaint.shouldPaint(visible: true, miniaturized: false, screensAsleep: true, appHidden: false))
        XCTAssertFalse(SpherePaint.shouldPaint(visible: true, miniaturized: false, screensAsleep: false, appHidden: true))
    }
    func testLowTier() {
        XCTAssertTrue(SpherePaint.isLowTier(env: [:], appleSilicon: false))
        XCTAssertFalse(SpherePaint.isLowTier(env: [:], appleSilicon: true))
        XCTAssertTrue(SpherePaint.isLowTier(env: ["ORBIT_LOW_GPU": "1"], appleSilicon: true))
        XCTAssertFalse(SpherePaint.isLowTier(env: ["ORBIT_LOW_GPU": "0"], appleSilicon: false))
    }
}
