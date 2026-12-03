import XCTest
@testable import Orbit42App
import Cool42Core
import Orbit42Core

/// 12-03 cool42 併進 Orbit42（P1）：沒有 cool42 守門員時，Orbit42 自己讀溫度、風扇
final class CoolSourceTests: XCTestCase {
    func testFreshOnlyWithin2Minutes() {
        let now = Date(timeIntervalSince1970: 1_796_300_000)
        let iso = ISO8601DateFormatter()
        func d(_ t: Date) -> Data { try! JSONSerialization.data(withJSONObject: ["time": iso.string(from: t), "controlTemp": 60]) }
        XCTAssertTrue(CoolSource.fresh(d(now - 30), now: now))
        XCTAssertFalse(CoolSource.fresh(d(now - 180), now: now), "守門員停了 3 分鐘：不用它的舊數字")
        XCTAssertFalse(CoolSource.fresh(Data("not json".utf8), now: now))
    }

    func testDefaultPrefixesByChip() {
        #if arch(x86_64)
        XCTAssertTrue(Config.defaultCPUPrefixes.contains("TC0"))          // Intel：TC0P、TC1C…
        #else
        XCTAssertEqual(Config.defaultCPUPrefixes, ["Tp", "Te"])           // Apple 晶片照舊
        #endif
    }

    /// 這台（開發機，有 SMC）沒有守門員狀態檔時，自己讀得到溫度和風扇，格式跟守門員的一樣（CoolParse 讀得懂）
    func testLocalFallbackOnThisMac() throws {
        setenv("ORBIT_COOL42_STATE", "/nonexistent/cool42-state.json", 1)
        defer { unsetenv("ORBIT_COOL42_STATE") }
        guard let d = CoolSource.stateData(now: Date().addingTimeInterval(3600)) else { throw XCTSkip("這台讀不到 SMC（虛擬機？）") }
        XCTAssertEqual(CoolSource.source(), "Orbit42 自己讀")
        let st = CoolParse.cool42(d, now: Date())
        XCTAssertTrue(st.known, "CoolParse 要讀得懂自己取樣的 JSON")
        XCTAssertTrue((st.temp ?? 0) > 10 && (st.temp ?? 0) < 125, "\(st.temp ?? -1)")
    }
}
