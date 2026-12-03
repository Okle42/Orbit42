import XCTest
@testable import Cool42Core

/// 12-03 Orbit42 P2：Intel 風扇控制（FS! 位元遮罩＋fpe2 目標轉速）的純邏輯
/// 實機格式（ssh lps，i5-7267U）：FS! ui16 2 bytes、F0Tg fpe2 2 bytes；M4：F0Md ui8、F0Tg flt 4 bytes
final class FanControlTests: XCTestCase {
    func testMaskForceAndRelease() {
        XCTAssertEqual(FanMask.forcing(0, fan: 0), 0b01)
        XCTAssertEqual(FanMask.forcing(0b01, fan: 1), 0b11)
        XCTAssertEqual(FanMask.forcing(0b11, fan: 1), 0b11)          // 已強制就不變（setFan 不重寫）
        XCTAssertEqual(FanMask.releasing(0b11, fan: 0), 0b10)        // 只放掉自己那顆，另一顆照舊
        XCTAssertEqual(FanMask.releasing(0b10, fan: 0), 0b10)
        XCTAssertTrue(FanMask.isForced(0b10, fan: 1))
        XCTAssertFalse(FanMask.isForced(0b10, fan: 0))
    }

    func testMaskIgnoresOutOfRangeFan() {
        XCTAssertEqual(FanMask.forcing(0b1, fan: 16), 0b1)
        XCTAssertEqual(FanMask.releasing(0b1, fan: -1), 0b1)
        XCTAssertFalse(FanMask.isForced(0xffff, fan: 16))
    }

    func testFpe2RoundTripsWithDecoder() {
        // 實機讀到的值：F0Mx 6300 → 6336 rpm、F0Mn 1388 → 1250 rpm
        XCTAssertEqual(SMCEncode.encode(6336, type: "fpe2", size: 2), [0x63, 0x00])
        XCTAssertEqual(SMCEncode.encode(1250, type: "fpe2", size: 2), [0x13, 0x88])
        let b = SMCEncode.encode(2500, type: "fpe2", size: 2)!
        XCTAssertEqual(SMC.Value(key: "F0Tg", type: "fpe2", size: 2, raw: b).double, 2500)
    }

    func testFloatMatchesAppleSiliconLayout() {
        let b = SMCEncode.encode(4020.5, type: "flt ", size: 4)!
        XCTAssertEqual(SMC.Value(key: "F0Tg", type: "flt ", size: 4, raw: b).double, 4020.5)
    }

    func testUi16BigEndian() {
        XCTAssertEqual(SMCEncode.ui16(0x0003), [0x00, 0x03])
        XCTAssertEqual(SMCEncode.encode(3, type: "ui16", size: 2), [0x00, 0x03])
    }

    func testRefusesUnknownOrMismatchedType() {
        XCTAssertNil(SMCEncode.encode(2000, type: "sp78", size: 2))
        XCTAssertNil(SMCEncode.encode(2000, type: "fpe2", size: 4))
        XCTAssertNil(SMCEncode.encode(-1, type: "fpe2", size: 2))
    }

    func testClampsInsteadOfOverflowing() {
        XCTAssertEqual(SMCEncode.encode(1e9, type: "fpe2", size: 2), [0xff, 0xff])
        XCTAssertEqual(SMCEncode.encode(999, type: "ui8 ", size: 1), [0xff])
    }
}
