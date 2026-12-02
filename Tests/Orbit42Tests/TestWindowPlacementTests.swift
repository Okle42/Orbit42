import XCTest
@testable import Orbit42

/// 12-02 Keng（T1202163806）「測試視窗預設一律開在螢幕外」：不帶任何位置變數就在所有螢幕外、透明；
/// ORBIT_TEST_ONSCREEN=1 而且有空螢幕才放上去
final class TestWindowPlacementTests: XCTestCase {
    // Keng 這台：主螢幕 1920×1080 在 (0,0)、左邊電視在 (-1920,0)
    let screens = [NSRect(x: 0, y: 0, width: 1920, height: 1080), NSRect(x: -1920, y: 0, width: 1920, height: 1080)]
    let size = NSSize(width: 1440, height: 900)
    func offAll(_ o: NSPoint) -> Bool { let r = NSRect(origin: o, size: size); return !screens.contains { $0.intersects(r) } }

    func testDefaultIsOffscreenEvenWithFreeScreen() {
        // 以前：有空螢幕（電視）就開在那裡、不透明
        let p = HiddenTestWindow.placement([:], size: size, screens: screens, free: screens[1])
        XCTAssertFalse(p.visible)
        XCTAssertTrue(offAll(p.origin), "\(p.origin)")
        // 舊的 ORBIT_TEST_FAR 照樣在螢幕外
        XCTAssertTrue(offAll(HiddenTestWindow.placement(["ORBIT_TEST_FAR": "1"], size: size, screens: screens, free: screens[1]).origin))
    }

    func testOnscreenOnlyWhenAskedAndFree() {
        let on = HiddenTestWindow.placement(["ORBIT_TEST_ONSCREEN": "1"], size: size, screens: screens, free: screens[1])
        XCTAssertTrue(on.visible)
        XCTAssertEqual(on.origin, NSPoint(x: -1920, y: 0))
        // 要求上螢幕但沒有空螢幕（只有一個螢幕或都被正式 Orbit42 佔著）⇒ 還是螢幕外
        let none = HiddenTestWindow.placement(["ORBIT_TEST_ONSCREEN": "1"], size: size, screens: screens, free: nil)
        XCTAssertFalse(none.visible)
        XCTAssertTrue(offAll(none.origin))
        XCTAssertFalse(HiddenTestWindow.wantsOnscreen(["ORBIT_TEST_ONSCREEN": "0"]))
        XCTAssertTrue(HiddenTestWindow.wantsOnscreen(["ORBIT_TEST_ONSCREEN": "true"]))
    }

    func testOffscreenStaysOutsideUnusualLayouts() {
        // 螢幕排在很遠的負座標也一樣在外面
        let far = [NSRect(x: -9000, y: -4000, width: 3840, height: 2160), NSRect(x: 0, y: 0, width: 1512, height: 982)]
        let p = HiddenTestWindow.placement([:], size: size, screens: far, free: nil)
        XCTAssertFalse(far.contains { $0.intersects(NSRect(origin: p.origin, size: size)) })
    }
}
